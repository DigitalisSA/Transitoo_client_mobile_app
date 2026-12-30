// lib/core/services/app_update_service.dart
// Self-update engine (no Play Store): resumable downloads, watchdog,
// auto-retry, live status-bar progress, AND install pre-flight:
// the APK's package / signature / versionCode are verified natively
// BEFORE the system installer opens — a signature mismatch (debug vs
// release build) now shows actionable guidance instead of the cryptic
// "package conflicts with an existing package" dialog.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants/api_constants.dart';
import '../localization/app_localizations.dart';
import '../navigation/app_navigator.dart';
import '../../screens/app_update_screen.dart';
import 'app_lifecycle_service.dart';
import 'connectivity_service.dart';

enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  readyToInstall,
  installing,
  error,
}

enum UpdateErrorKind { none, offline, network, server, incomplete }

/// Why the pre-flight refused to open the installer.
enum UpdateInstallBlock { none, signature, package, version, parse }

class UpdateInfo {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final int? apkSize;
  final String releaseNotes;
  final int minSupportedVersionCode;
  final bool forceUpdate;

  const UpdateInfo({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    this.apkSize,
    required this.releaseNotes,
    required this.minSupportedVersionCode,
    required this.forceUpdate,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> j) => UpdateInfo(
    versionCode: (j['latestVersionCode'] as num?)?.toInt() ?? 0,
    versionName: j['latestVersionName']?.toString() ?? '',
    apkUrl: j['apkUrl']?.toString() ?? '',
    apkSize: (j['apkSize'] as num?)?.toInt(),
    releaseNotes: j['releaseNotes']?.toString() ?? '',
    minSupportedVersionCode:
        (j['minSupportedVersionCode'] as num?)?.toInt() ?? 1,
    forceUpdate: j['forceUpdate'] == true,
  );
}

class AppUpdateService extends ChangeNotifier {
  AppUpdateService._();
  static final AppUpdateService instance = AppUpdateService._();

  static const MethodChannel _native = MethodChannel(
    'com.transitoo/app_update',
  );
  static const MethodChannel _fg = MethodChannel(
    'com.transitoo/foreground_service',
  );

  static const String _dismissedAtKey = 'dismissed_update_at';
  static const Duration _dismissCooldown = Duration(hours: 24);
  static const String _dismissedKey = 'dismissed_update_code';
  static const String _dismissCountKey = 'dismissed_update_count';
  static const Duration _checkInterval = Duration(minutes: 5);

  static const String _metaCodeKey = 'update_dl_code';
  static const String _metaReceivedKey = 'update_dl_received';
  static const String _metaTotalKey = 'update_dl_total';
  static const String _metaStateKey = 'update_dl_state';

  PackageInfo? _pkg;
  UpdateInfo? info;
  UpdateStatus status = UpdateStatus.idle;
  double progress = 0;
  int receivedBytes = 0;
  int totalBytes = 0;
  String? error;
  UpdateErrorKind errorKind = UpdateErrorKind.none;
  String? installError;

  /// NEW — pre-flight verdict for the downloaded APK.
  UpdateInstallBlock installBlock = UpdateInstallBlock.none;
  bool get isInstallBlocked => installBlock != UpdateInstallBlock.none;

  double speedBps = 0;
  int? etaSeconds;

  String? _apkPath;
  int _partialBytes = 0;
  DateTime? _lastCheck;
  bool _sheetOpen = false;
  bool _promptedThisSession = false;
  bool _forceShown = false;
  bool _initialized = false;

  bool _cancelRequested = false;
  bool _autoResumeArmed = false;
  int _retryAttempt = 0;
  Timer? _retryTimer;
  Timer? _watchdog;
  HttpClient? _activeClient;
  StreamSubscription<bool>? _connectivitySub;

  int _lastUiNotify = 0;
  int _lastNativeNotify = 0;
  int _lastMetaWrite = 0;
  int _speedWindowBytes = 0;
  int _speedWindowStart = 0;

  int get currentCode => int.tryParse(_pkg?.buildNumber ?? '0') ?? 0;
  String get currentVersion => _pkg?.version ?? '';

  bool get isMandatory =>
      info != null &&
      (info!.forceUpdate || currentCode < info!.minSupportedVersionCode);

  bool get hasUpdate =>
      info != null &&
      info!.versionCode > currentCode &&
      info!.apkUrl.isNotEmpty;

  bool get isDownloading => status == UpdateStatus.downloading;
  bool get hasPartial =>
      receivedBytes > 0 && status != UpdateStatus.readyToInstall;

  static String formatBytes(num bytes) {
    if (bytes >= 1048576) return '${(bytes / 1048576).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${bytes.toInt()} B';
  }

  String? get etaText {
    final s = etaSeconds;
    if (s == null || s <= 0) return null;
    if (s < 60) return '$s s';
    final m = s ~/ 60;
    return '$m min';
  }

  // ── Service-level strings (EN + FR fallbacks, locale-aware) ──
  static const Map<String, String> _fallbackEn = {
    'update.failed': 'Download failed. Check your connection and retry.',
    'update.offline':
        "No internet connection. The download will resume automatically when you're back online.",
    'update.incomplete': 'The download was incomplete. Please try again.',
    'update.serverError':
        'The update server returned an error ({code}). Please try again.',
    'update.installFailed': 'Could not open the installer. Please try again.',
    'update.notifDownloadingTitle': 'Downloading Transitoo update',
    'update.notifReadyTitle': 'Update ready to install',
    'update.notifReadyBody':
        'Tap to open Transitoo and install version {version}.',
    'update.notifFailedTitle': 'Update download paused',
    'update.notifFailedBody': 'Tap to resume the download.',
    // NEW — pre-flight guidance
    'update.verifySignature':
        "This update was signed with a different key than the app on this phone (usually a development build), so Android can't install it over the current one. Uninstall Transitoo, then install the new version from the download page. Your account and orders are safe — just sign in again with your phone number.",
    'update.verifyPackage':
        "The downloaded file doesn't match this app. Please download the update from the official page.",
    'update.verifyVersion':
        'The update file is not newer than your installed version. Check again later, or get the latest version from the download page.',
    'update.verifyParse':
        'The downloaded file is damaged. Download the update again.',
    'update.openDownloadPage': 'Open download page',
    'update.redownload': 'Download again',
    'update.checkAgain': 'Check again',
  };

  static const Map<String, String> _fallbackFr = {
    'update.verifySignature':
        "Cette mise à jour est signée avec une clé différente de celle de l'application installée (souvent une version de développement). Android ne peut donc pas l'installer par-dessus. Désinstallez Transitoo, puis installez la nouvelle version depuis la page de téléchargement. Votre compte et vos commandes sont en sécurité — reconnectez-vous simplement avec votre numéro.",
    'update.verifyPackage':
        "Le fichier téléchargé ne correspond pas à cette application. Téléchargez la mise à jour depuis la page officielle.",
    'update.verifyVersion':
        "Le fichier de mise à jour n'est pas plus récent que votre version installée. Vérifiez à nouveau plus tard, ou récupérez la dernière version sur la page de téléchargement.",
    'update.verifyParse':
        'Le fichier téléchargé est endommagé. Téléchargez à nouveau la mise à jour.',
    'update.openDownloadPage': 'Ouvrir la page de téléchargement',
    'update.redownload': 'Télécharger à nouveau',
    'update.checkAgain': 'Vérifier à nouveau',
  };

  String _t(String key, [Map<String, dynamic>? args]) {
    final ctx = AppNavigator.context;
    if (ctx != null) {
      try {
        final s = AppLocalizations.of(ctx).t(key, args);
        if (s != key) return s;
      } catch (_) {}
    }
    String lang = 'en';
    if (ctx != null) {
      try {
        lang = Localizations.localeOf(ctx).languageCode;
      } catch (_) {}
    }
    final fallback = lang == 'fr' ? _fallbackFr : _fallbackEn;
    var s = fallback[key] ?? _fallbackEn[key] ?? key;
    args?.forEach((k, v) => s = s.replaceAll('{$k}', v.toString()));
    return s;
  }

  // ═══ INIT ═══
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    _pkg = await PackageInfo.fromPlatform();

    try {
      final dir = await _updatesDir();
      if (await dir.exists()) {
        await for (final f in dir.list()) {
          if (f is! File) continue;
          final name = f.uri.pathSegments.last;
          final match = RegExp(
            r'transitoo-(\d+)\.apk(\.part)?$',
          ).firstMatch(name);
          if (match == null) continue;
          final code = int.tryParse(match.group(1) ?? '') ?? 0;
          if (code <= currentCode) await f.delete();
        }
      }
      final prefs = await SharedPreferences.getInstance();
      final metaCode = prefs.getInt(_metaCodeKey) ?? 0;
      if (metaCode <= currentCode) {
        await prefs.remove(_metaCodeKey);
        await prefs.remove(_metaReceivedKey);
        await prefs.remove(_metaTotalKey);
        await prefs.remove(_metaStateKey);
      }
    } catch (_) {}

    ConnectivityService.instance.startMonitoring();
    _connectivitySub?.cancel();
    _connectivitySub = ConnectivityService.instance.connectivityStream.listen((
      online,
    ) {
      if (!online) return;
      if (status == UpdateStatus.error &&
          _autoResumeArmed &&
          info != null &&
          (errorKind == UpdateErrorKind.offline ||
              errorKind == UpdateErrorKind.network)) {
        _retryTimer?.cancel();
        _retryAttempt = 0;
        _runDownloadAttempt();
      }
    });

    notifyListeners();
  }

  Future<Directory> _updatesDir() async {
    final base = await getTemporaryDirectory();
    final dir = Directory('${base.path}/updates');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<String> _apkFilePath(int code) async =>
      '${(await _updatesDir()).path}/transitoo-$code.apk';

  // ═══ CHECK ═══
  Future<UpdateInfo?> checkNow({bool force = false}) async {
    if (!Platform.isAndroid) return null;
    await init();

    if (status == UpdateStatus.downloading ||
        status == UpdateStatus.installing) {
      return hasUpdate ? info : null;
    }
    if (!force &&
        _lastCheck != null &&
        DateTime.now().difference(_lastCheck!) < _checkInterval) {
      return hasUpdate ? info : null;
    }
    _lastCheck = DateTime.now();

    status = UpdateStatus.checking;
    notifyListeners();

    try {
      final uri = Uri.parse(ApiConstants.appVersionEndpoint).replace(
        queryParameters: {'platform': 'android', 'current': '$currentCode'},
      );
      final res = await http
          .get(uri, headers: {'accept': 'application/json'})
          .timeout(const Duration(seconds: 15));

      if (res.statusCode != 200) {
        status =
            (info != null && hasUpdate)
                ? UpdateStatus.available
                : UpdateStatus.idle;
        notifyListeners();
        return hasUpdate ? info : null;
      }

      final decoded = jsonDecode(res.body);
      final data = decoded is Map ? decoded['data'] : null;
      if (data is! Map<String, dynamic>) {
        info = null;
        status = UpdateStatus.upToDate;
        notifyListeners();
        return null;
      }

      final parsed = UpdateInfo.fromJson(data);
      if (parsed.versionCode > currentCode && parsed.apkUrl.isNotEmpty) {
        info = parsed;
        await _reconcileFiles(parsed);
        error = null;
        notifyListeners();
        return parsed;
      }

      info = null;
      error = null;
      errorKind = UpdateErrorKind.none;
      installBlock = UpdateInstallBlock.none;
      installError = null;
      receivedBytes = 0;
      totalBytes = 0;
      progress = 0;
      status = UpdateStatus.upToDate;
      notifyListeners();
      return null;
    } catch (e) {
      print('[AppUpdate] Check failed: $e');
      if (info != null && hasUpdate) {
        status =
            error != null
                ? UpdateStatus.error
                : (_apkPath != null
                    ? UpdateStatus.readyToInstall
                    : UpdateStatus.available);
        notifyListeners();
        return info;
      }
      status = UpdateStatus.idle;
      notifyListeners();
      return null;
    }
  }

  Future<void> _reconcileFiles(UpdateInfo latest) async {
    try {
      final dir = await _updatesDir();
      await for (final f in dir.list()) {
        if (f is! File) continue;
        final name = f.uri.pathSegments.last;
        final match = RegExp(
          r'transitoo-(\d+)\.apk(\.part)?$',
        ).firstMatch(name);
        if (match == null) continue;
        final code = int.tryParse(match.group(1) ?? '') ?? 0;
        if (code != latest.versionCode) await f.delete();
      }

      final finalPath = await _apkFilePath(latest.versionCode);
      final finalFile = File(finalPath);

      if (await finalFile.exists()) {
        final expected = latest.apkSize ?? 0;
        final len = await finalFile.length();
        if (expected <= 0 || len == expected) {
          _apkPath = finalPath;
          _partialBytes = 0;
          receivedBytes = len;
          totalBytes = expected > 0 ? expected : len;
          progress = 1;
          error = null;
          errorKind = UpdateErrorKind.none;
          installBlock = UpdateInstallBlock.none;
          installError = null;
          status = UpdateStatus.readyToInstall;
          return;
        }
        await finalFile.delete();
      }

      _apkPath = null;
      final part = File('$finalPath.part');
      _partialBytes = await part.exists() ? await part.length() : 0;

      if (_partialBytes > 0) {
        final prefs = await SharedPreferences.getInstance();
        final metaCode = prefs.getInt(_metaCodeKey) ?? 0;
        final metaTotal =
            metaCode == latest.versionCode
                ? (prefs.getInt(_metaTotalKey) ?? 0)
                : 0;
        receivedBytes = _partialBytes;
        totalBytes = latest.apkSize ?? (metaTotal > 0 ? metaTotal : 0);
        progress =
            totalBytes > 0 ? (_partialBytes / totalBytes).clamp(0.0, 1.0) : 0;
        status = error != null ? UpdateStatus.error : UpdateStatus.available;
      } else {
        receivedBytes = 0;
        totalBytes = latest.apkSize ?? 0;
        progress = 0;
        error = null;
        errorKind = UpdateErrorKind.none;
        status = UpdateStatus.available;
      }
    } catch (e) {
      print('[AppUpdate] Reconcile failed: $e');
      status = UpdateStatus.available;
    }
  }

  // ═══ PROMPT ═══
  // CALM PROMPTING RULES:
  //  • Mandatory updates always show (unchanged).
  //  • Optional updates: at most once per session, and the persisted
  //    snooze is ALWAYS honored — even with a partial download.
  //    (The old `activeFlow` bypass made "Later" useless once
  //    receivedBytes > 0 — the reported bug.)
  //  • Each "Later" escalates the snooze: 24 h → 48 h → … cap 7 days.
  //  • Only an EXPLICIT user action (Profile → Check for updates,
  //    ignoreDismiss: true) bypasses the snooze.
  Future<void> maybePrompt({bool ignoreDismiss = false}) async {
    if (!hasUpdate) return;
    final nav = AppNavigator.navigator;
    if (nav == null) return;

    if (isMandatory) {
      if (_forceShown) return;
      _forceShown = true;
      nav.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const ForceUpdateScreen()),
        (route) => false,
      );
      return;
    }

    if (_sheetOpen) return;
    if (!ignoreDismiss && _promptedThisSession) return;

    if (!ignoreDismiss) {
      final prefs = await SharedPreferences.getInstance();
      final dismissedCode = prefs.getInt(_dismissedKey) ?? 0;
      final dismissedAt = prefs.getInt(_dismissedAtKey) ?? 0;
      final count = prefs.getInt(_dismissCountKey) ?? 1;
      final multiplier = count < 1 ? 1 : (count > 7 ? 7 : count);
      final snoozed =
          dismissedCode == info!.versionCode &&
          DateTime.now().millisecondsSinceEpoch - dismissedAt <
              (_dismissCooldown * multiplier).inMilliseconds;
      if (snoozed) return;
    }

    final ctx = AppNavigator.context;
    if (ctx == null) return;
    _sheetOpen = true;
    _promptedThisSession = true;
    showModalBottomSheet(
      context: ctx,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const UpdateSheet(),
    ).whenComplete(() => _sheetOpen = false);
  }

  Future<void> dismiss() async {
    if (info == null) return;
    final prefs = await SharedPreferences.getInstance();
    final previousCode = prefs.getInt(_dismissedKey) ?? 0;
    // Same version dismissed again → escalate; new version → restart at 1.
    final count =
        previousCode == info!.versionCode
            ? (prefs.getInt(_dismissCountKey) ?? 0) + 1
            : 1;
    await prefs.setInt(_dismissedKey, info!.versionCode);
    await prefs.setInt(_dismissCountKey, count);
    await prefs.setInt(_dismissedAtKey, DateTime.now().millisecondsSinceEpoch);
  }

  Future<bool> checkAndPromptNow() async {
    await checkNow(force: true);
    if (hasUpdate) {
      await maybePrompt(ignoreDismiss: true);
      return true;
    }
    return false;
  }

  // ═══ DOWNLOAD ═══
  Future<void> startDownload() async {
    if (info == null ||
        status == UpdateStatus.downloading ||
        status == UpdateStatus.installing) {
      return;
    }
    _cancelRequested = false;
    _autoResumeArmed = true;
    _retryAttempt = 0;
    _retryTimer?.cancel();
    error = null;
    errorKind = UpdateErrorKind.none;
    installError = null;
    installBlock = UpdateInstallBlock.none;
    await _runDownloadAttempt();
  }

  Future<void> _runDownloadAttempt() async {
    if (info == null || _cancelRequested) return;
    final manifest = info!;

    status = UpdateStatus.downloading;
    error = null;
    notifyListeners();

    final finalPath = await _apkFilePath(manifest.versionCode);
    final part = File('$finalPath.part');
    File? partRef = part;
    IOSink? sink;
    HttpClient? client;
    int existing = 0;
    bool serverIgnoredRange = false;

    try {
      existing = await part.exists() ? await part.length() : 0;
      receivedBytes = existing;
      if (totalBytes <= 0) totalBytes = manifest.apkSize ?? 0;
      progress = totalBytes > 0 ? (existing / totalBytes).clamp(0.0, 1.0) : 0;

      client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      _activeClient = client;

      final request = await client.getUrl(Uri.parse(manifest.apkUrl));
      request.followRedirects = true;
      request.maxRedirects = 5;
      if (existing > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existing-');
      }

      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );

      if (response.statusCode == 200 && existing > 0) {
        serverIgnoredRange = true;
        existing = 0;
        receivedBytes = 0;
        await part.delete();
      } else if (response.statusCode != 200 && response.statusCode != 206) {
        throw _HttpStatusException(response.statusCode);
      }

      if (response.contentLength > 0) {
        totalBytes = existing + response.contentLength;
      } else if (manifest.apkSize != null && manifest.apkSize! > 0) {
        totalBytes = manifest.apkSize!;
      }

      sink = part.openWrite(
        mode:
            (existing > 0 && !serverIgnoredRange)
                ? FileMode.append
                : FileMode.write,
      );

      _nativeStart();
      _persistMeta('downloading');

      _speedWindowBytes = 0;
      _speedWindowStart = DateTime.now().millisecondsSinceEpoch;
      speedBps = 0;
      etaSeconds = null;
      notifyListeners();

      void kickWatchdog() {
        _watchdog?.cancel();
        _watchdog = Timer(const Duration(seconds: 25), () {
          try {
            client?.close(force: true);
          } catch (_) {}
        });
      }

      kickWatchdog();

      await for (final chunk in response) {
        if (_cancelRequested) break;
        kickWatchdog();
        sink.add(chunk);
        receivedBytes += chunk.length;
        _speedWindowBytes += chunk.length;

        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - _lastUiNotify > 120) {
          _lastUiNotify = now;
          progress =
              totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0;
          final windowMs = now - _speedWindowStart;
          if (windowMs >= 500) {
            final instant = _speedWindowBytes * 1000.0 / windowMs;
            speedBps =
                speedBps == 0 ? instant : (speedBps * 0.6 + instant * 0.4);
            etaSeconds =
                (speedBps > 0 && totalBytes > receivedBytes)
                    ? ((totalBytes - receivedBytes) / speedBps).round()
                    : null;
            _speedWindowBytes = 0;
            _speedWindowStart = now;
          }
          notifyListeners();
        }
        if (now - _lastNativeNotify > 600) {
          _lastNativeNotify = now;
          _nativeUpdate();
        }
        if (now - _lastMetaWrite > 2000) {
          _lastMetaWrite = now;
          _persistMeta('downloading');
        }
      }

      _watchdog?.cancel();
      _watchdog = null;
      await sink.flush();
      await sink.close();
      sink = null;
      client.close();
      _activeClient = null;

      if (_cancelRequested) {
        await _finalizePause();
        return;
      }

      final len = await part.length();
      if (totalBytes > 0 && len != totalBytes) {
        await part.delete();
        throw const _IncompleteException();
      }

      await part.rename(finalPath);
      _apkPath = finalPath;
      _partialBytes = 0;
      receivedBytes = len;
      progress = 1;
      speedBps = 0;
      etaSeconds = null;
      error = null;
      errorKind = UpdateErrorKind.none;
      installBlock = UpdateInstallBlock.none;
      installError = null;
      status = UpdateStatus.readyToInstall;
      _autoResumeArmed = false;
      _persistMeta('ready');
      _nativeFinish(success: true);
      notifyListeners();
    } catch (e) {
      _watchdog?.cancel();
      _watchdog = null;
      try {
        await sink?.close();
      } catch (_) {}
      try {
        client?.close(force: true);
      } catch (_) {}
      _activeClient = null;

      if (_cancelRequested) {
        await _finalizePause();
        return;
      }

      UpdateErrorKind kind;
      String message;
      if (e is _HttpStatusException) {
        kind = UpdateErrorKind.server;
        message = _t('update.serverError', {'code': '${e.code}'});
      } else if (e is _IncompleteException) {
        kind = UpdateErrorKind.incomplete;
        message = _t('update.incomplete');
      } else if (e is SocketException ||
          e is HttpException ||
          e is HandshakeException ||
          e is TimeoutException) {
        final online = ConnectivityService.instance.isAvailable;
        kind = online ? UpdateErrorKind.network : UpdateErrorKind.offline;
        message = online ? _t('update.failed') : _t('update.offline');
      } else {
        kind = UpdateErrorKind.network;
        message = _t('update.failed');
      }

      try {
        _partialBytes = await partRef.exists() ? await partRef.length() : 0;
      } catch (_) {
        _partialBytes = 0;
      }
      receivedBytes = _partialBytes;
      progress =
          totalBytes > 0 ? (_partialBytes / totalBytes).clamp(0.0, 1.0) : 0;
      speedBps = 0;
      etaSeconds = null;
      error = message;
      errorKind = kind;
      status = UpdateStatus.error;
      _persistMeta('error');
      _nativeFinish(success: false);
      notifyListeners();
      print('[AppUpdate] Download failed ($kind): $e');

      if (_autoResumeArmed &&
          (kind == UpdateErrorKind.network ||
              kind == UpdateErrorKind.offline) &&
          ConnectivityService.instance.isAvailable &&
          _retryAttempt < 5) {
        const backoffs = [3, 8, 15, 30, 60];
        final delay = backoffs[_retryAttempt.clamp(0, 4)];
        _retryAttempt++;
        _retryTimer?.cancel();
        _retryTimer = Timer(Duration(seconds: delay), () {
          if (!_cancelRequested &&
              status == UpdateStatus.error &&
              info != null) {
            _runDownloadAttempt();
          }
        });
      }
    }
  }

  Future<void> pauseDownload() async {
    _cancelRequested = true;
    _autoResumeArmed = false;
    _retryTimer?.cancel();
    _retryTimer = null;
    if (status == UpdateStatus.downloading) {
      try {
        _activeClient?.close(force: true);
      } catch (_) {}
    } else {
      await _finalizePause();
    }
  }

  void cancelDownload() => pauseDownload();

  Future<void> _finalizePause() async {
    _watchdog?.cancel();
    _watchdog = null;
    _retryTimer?.cancel();
    if (info != null) {
      try {
        final part = File('${await _apkFilePath(info!.versionCode)}.part');
        _partialBytes = await part.exists() ? await part.length() : 0;
      } catch (_) {}
    }
    receivedBytes = _partialBytes;
    progress =
        totalBytes > 0 ? (_partialBytes / totalBytes).clamp(0.0, 1.0) : 0;
    speedBps = 0;
    etaSeconds = null;
    error = null;
    errorKind = UpdateErrorKind.none;
    status = UpdateStatus.available;
    _cancelRequested = false;
    _persistMeta('paused');
    _nativeCancel();
    notifyListeners();
  }

  Future<void> _persistMeta(String state) async {
    try {
      if (info == null) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_metaCodeKey, info!.versionCode);
      await prefs.setInt(_metaReceivedKey, receivedBytes);
      await prefs.setInt(_metaTotalKey, totalBytes);
      await prefs.setString(_metaStateKey, state);
    } catch (_) {}
  }

  // ═══ STATUS-BAR NOTIFICATION ═══
  Map<String, dynamic> _notifPayload() {
    final pct = totalBytes > 0 ? (progress * 100).round().clamp(0, 100) : -1;
    final body =
        totalBytes > 0
            ? '$pct%  ·  ${formatBytes(receivedBytes)} / ${formatBytes(totalBytes)}'
            : formatBytes(receivedBytes);
    return {
      'title': _t('update.notifDownloadingTitle'),
      'body': body,
      'progress': pct,
    };
  }

  Future<void> _nativeStart() async {
    if (!Platform.isAndroid) return;
    try {
      await _fg.invokeMethod('startDownload', _notifPayload());
    } catch (e) {
      print('[AppUpdate] native start failed: $e');
    }
  }

  Future<void> _nativeUpdate() async {
    if (!Platform.isAndroid) return;
    try {
      await _fg.invokeMethod('updateDownload', _notifPayload());
    } catch (_) {}
  }

  Future<void> _nativeFinish({required bool success}) async {
    if (!Platform.isAndroid) return;
    final showResult = !AppLifecycleService.instance.isInForeground;
    try {
      await _fg.invokeMethod('finishDownload', {
        'showResult': showResult,
        'success': success,
        'title':
            success
                ? _t('update.notifReadyTitle')
                : _t('update.notifFailedTitle'),
        'body':
            success
                ? _t('update.notifReadyBody', {
                  'version': info?.versionName ?? '',
                })
                : _t('update.notifFailedBody'),
      });
    } catch (_) {}
  }

  Future<void> _nativeCancel() async {
    if (!Platform.isAndroid) return;
    try {
      await _fg.invokeMethod('cancelDownload');
    } catch (_) {}
  }

  // ═══ INSTALL ═══
  Future<bool> ensureInstallPermission() async {
    try {
      final can =
          await _native.invokeMethod<bool>('canRequestInstalls') ?? true;
      if (!can) await _native.invokeMethod('openInstallSettings');
      return can;
    } catch (_) {
      return true;
    }
  }

  /// NEW — native pre-flight. Returns null when the channel fails
  /// (fail-open: the system installer remains the final authority).
  Future<_ApkVerdict?> _verifyApk(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _native.invokeMethod<Map<dynamic, dynamic>>(
        'verifyApk',
        {'path': path},
      );
      if (res == null) return null;
      return _ApkVerdict(
        ok: res['ok'] == true,
        reason: res['reason']?.toString() ?? '',
        apkVersionCode: (res['apkVersionCode'] as num?)?.toInt(),
      );
    } catch (e) {
      print('[AppUpdate] verifyApk channel error (fail-open): $e');
      return null;
    }
  }

  Future<void> install() async {
    installError = null;
    installBlock = UpdateInstallBlock.none;

    if (_apkPath == null && info != null) {
      final f = File(await _apkFilePath(info!.versionCode));
      if (await f.exists()) _apkPath = f.path;
    }

    if (_apkPath == null || !await File(_apkPath!).exists()) {
      _apkPath = null;
      receivedBytes = 0;
      _partialBytes = 0;
      progress = 0;
      error = _t('update.incomplete');
      errorKind = UpdateErrorKind.incomplete;
      status = UpdateStatus.error;
      notifyListeners();
      return;
    }

    // ── PRE-FLIGHT: never open an installer that is guaranteed to fail ──
    final verdict = await _verifyApk(_apkPath!);
    if (verdict != null && !verdict.ok) {
      switch (verdict.reason) {
        case 'signature':
          installBlock = UpdateInstallBlock.signature;
          installError = _t('update.verifySignature');
          break;
        case 'package':
          installBlock = UpdateInstallBlock.package;
          installError = _t('update.verifyPackage');
          break;
        case 'version':
          installBlock = UpdateInstallBlock.version;
          installError = _t('update.verifyVersion');
          break;
        default:
          installBlock = UpdateInstallBlock.parse;
          installError = _t('update.verifyParse');
      }
      status = UpdateStatus.readyToInstall;
      notifyListeners();
      print(
        '[AppUpdate] Install blocked: ${verdict.reason} '
        '(apk vc=${verdict.apkVersionCode}, installed vc=$currentCode)',
      );
      return;
    }

    status = UpdateStatus.installing;
    notifyListeners();
    try {
      await _native.invokeMethod('installApk', {'path': _apkPath});
      status = UpdateStatus.readyToInstall;
      notifyListeners();
    } catch (e) {
      installError = _t('update.installFailed');
      status = UpdateStatus.readyToInstall;
      notifyListeners();
    }
  }

  /// NEW — opens the official APK URL in the browser (manual recovery
  /// path when the pre-flight blocks the in-app install).
  Future<void> openDownloadPage() async {
    final url = info?.apkUrl;
    if (url == null || url.isEmpty) return;
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      print('[AppUpdate] openDownloadPage failed: $e');
    }
  }

  /// NEW — deletes the corrupt artifact and restarts a clean download.
  Future<void> redownload() async {
    if (info == null) return;
    try {
      final f = File(await _apkFilePath(info!.versionCode));
      if (await f.exists()) await f.delete();
      final p = File('${f.path}.part');
      if (await p.exists()) await p.delete();
    } catch (_) {}
    _apkPath = null;
    _partialBytes = 0;
    receivedBytes = 0;
    progress = 0;
    installBlock = UpdateInstallBlock.none;
    installError = null;
    error = null;
    errorKind = UpdateErrorKind.none;
    status = UpdateStatus.available;
    notifyListeners();
    await startDownload();
  }

  void dispose() {
    _retryTimer?.cancel();
    _watchdog?.cancel();
    _connectivitySub?.cancel();
    _nativeCancel();
    super.dispose();
  }
}

class _ApkVerdict {
  final bool ok;
  final String reason;
  final int? apkVersionCode;
  const _ApkVerdict({
    required this.ok,
    required this.reason,
    this.apkVersionCode,
  });
}

class _HttpStatusException implements Exception {
  final int code;
  const _HttpStatusException(this.code);
  @override
  String toString() => 'HTTP $code';
}

class _IncompleteException implements Exception {
  const _IncompleteException();
  @override
  String toString() => 'Incomplete download';
}
