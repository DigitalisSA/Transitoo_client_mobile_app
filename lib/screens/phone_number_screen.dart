// lib/screens/phone_number_screen.dart
// Apple-style phone entry.
// FIX: keyboard-aware layout — content scrolls & centers, the CTA is pinned
// with guaranteed spacing above the field AND above the keyboard.
// NEW: live 3-3-3 formatting, inline validation + shake, working country
// picker (iOS sheet), animated hero shrink, iOS push parallax to OTP.
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../core/localization/app_localizations.dart';
import '../core/services/auth_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import 'otp_verification_screen.dart';

// ── Screen-local strings (EN/FR, matches the app's two locales) ──
const Map<String, Map<String, String>> _strings = {
  'en': {
    'countryTitle': 'Country or region',
    'privacy': 'Your number is only used to sign in and secure your account.',
  },
  'fr': {
    'countryTitle': 'Pays ou région',
    'privacy':
        'Votre numéro sert uniquement à vous connecter et à sécuriser votre compte.',
  },
};

class _Country {
  final String en;
  final String fr;
  final String flag;
  final String dial;
  final int digits; // expected national number length
  final String example;
  const _Country(
    this.en,
    this.fr,
    this.flag,
    this.dial,
    this.digits,
    this.example,
  );
  String name(String lang) => lang == 'fr' ? fr : en;
}

const List<_Country> _countries = [
  _Country('Cameroon', 'Cameroun', '🇨🇲', '+237', 9, '6XX XXX XXX'),
  _Country(
    "Côte d'Ivoire",
    "Côte d'Ivoire",
    '🇨🇮',
    '+225',
    10,
    '07 XX XX XX XX',
  ),
  _Country('Senegal', 'Sénégal', '🇸🇳', '+221', 9, '77 XXX XX XX'),
  _Country('Gabon', 'Gabon', '🇬🇦', '+241', 9, '0XX XX XX XX'),
  _Country('Congo', 'Congo', '🇨🇬', '+242', 9, '06 XXX XX XX'),
  _Country('DR Congo', 'RD Congo', '🇨🇩', '+243', 9, '81 XXX XX XX'),
  _Country('Chad', 'Tchad', '🇹🇩', '+235', 8, '66 XX XX XX'),
  _Country(
    'Central African Rep.',
    'Centrafrique',
    '🇨🇫',
    '+236',
    8,
    '70 XX XX XX',
  ),
  _Country('Benin', 'Bénin', '🇧🇯', '+229', 8, '97 XX XX XX'),
  _Country('Togo', 'Togo', '🇹🇬', '+228', 8, '90 XX XX XX'),
  _Country('Nigeria', 'Nigéria', '🇳🇬', '+234', 10, '803 XXX XXXX'),
  _Country('Ghana', 'Ghana', '🇬🇭', '+233', 9, '24 XXX XXXX'),
  _Country('France', 'France', '🇫🇷', '+33', 9, '6 12 34 56 78'),
  _Country('Belgium', 'Belgique', '🇧🇪', '+32', 9, '470 12 34 56'),
  _Country('United Kingdom', 'Royaume-Uni', '🇬🇧', '+44', 10, '7400 123456'),
  _Country('United States', 'États-Unis', '🇺🇸', '+1', 10, '202 555 0123'),
  _Country('Canada', 'Canada', '🇨🇦', '+1', 10, '416 555 0123'),
];

String _formatDigits(String d) {
  final b = StringBuffer();
  for (var i = 0; i < d.length; i++) {
    if (i > 0 && i % 3 == 0) b.write(' ');
    b.write(d[i]);
  }
  return b.toString();
}

class _PhoneFormatter extends TextInputFormatter {
  final int maxDigits;
  const _PhoneFormatter(this.maxDigits);
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length > maxDigits) digits = digits.substring(0, maxDigits);
    final text = _formatDigits(digits);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

class PhoneNumberScreen extends StatefulWidget {
  const PhoneNumberScreen({super.key});
  @override
  State<PhoneNumberScreen> createState() => _PhoneNumberScreenState();
}

class _PhoneNumberScreenState extends State<PhoneNumberScreen>
    with TickerProviderStateMixin {
  final _phoneController = TextEditingController();
  final _phoneFocus = FocusNode();
  _Country _country = _countries.first;
  bool _isLoading = false;
  String? _error;

  late final AnimationController _entrance;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;
  late final AnimationController _shake;

  @override
  void initState() {
    super.initState();
    _entrance = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    _fade = CurvedAnimation(parent: _entrance, curve: Curves.easeOut);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.05),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _entrance, curve: Curves.easeOutCubic));
    _shake = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    _phoneFocus.addListener(() {
      if (mounted) setState(() {});
    });
    _entrance.forward();
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _phoneFocus.dispose();
    _entrance.dispose();
    _shake.dispose();
    super.dispose();
  }

  String get _digits => _phoneController.text.replaceAll(RegExp(r'\D'), '');
  String get _lang => Localizations.localeOf(context).languageCode;
  String _s(String key) => (_strings[_lang] ?? _strings['en']!)[key] ?? key;

  bool get _isValid {
    if (_digits.length != _country.digits) return false;
    if (_country.dial == '+237' && !_digits.startsWith('6')) return false;
    return true;
  }

  Future<void> _pickCountry() async {
    if (_isLoading) return;
    FocusScope.of(context).unfocus();
    final picked = await showModalBottomSheet<_Country>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CountryPickerSheet(selected: _country, lang: _lang),
    );
    if (picked == null || !mounted || picked.dial == _country.dial) return;
    HapticFeedback.selectionClick();
    var d = _digits;
    if (d.length > picked.digits) d = d.substring(0, picked.digits);
    setState(() {
      _country = picked;
      _error = null;
      _phoneController.value = TextEditingValue(
        text: _formatDigits(d),
        selection: TextSelection.collapsed(offset: _formatDigits(d).length),
      );
    });
  }

  Future<void> _handleNext() async {
    if (_isLoading) return;
    final l = AppLocalizations.of(context);
    FocusScope.of(context).unfocus();
    if (!_isValid) {
      HapticFeedback.mediumImpact();
      _shake.forward(from: 0);
      setState(() => _error = l.t('auth.invalidPhone'));
      return;
    }
    final phone = '${_country.dial}$_digits';
    final display = _phoneController.text;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    final result = await AuthService.sendOtp(phone: phone);
    if (!mounted) return;
    setState(() => _isLoading = false);
    if (result['success'] == true) {
      Navigator.of(context).push(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 380),
          reverseTransitionDuration: const Duration(milliseconds: 320),
          pageBuilder:
              (_, __, ___) => OtpVerificationScreen(
                phone: phone,
                countryCode: _country.dial,
                rawIdentifier: display,
              ),
          // iOS push: new page slides in, previous page parallaxes left.
          transitionsBuilder: (_, anim, secondary, child) {
            return SlideTransition(
              position: anim.drive(
                Tween(
                  begin: const Offset(1, 0),
                  end: Offset.zero,
                ).chain(CurveTween(curve: Curves.easeOutCubic)),
              ),
              child: SlideTransition(
                position: secondary.drive(
                  Tween(begin: Offset.zero, end: const Offset(-0.28, 0)),
                ),
                child: child,
              ),
            );
          },
        ),
      );
    } else {
      _showSnackBar(l.t('auth.failedOtp'), isError: true);
    }
  }

  void _showSnackBar(String message, {required bool isError}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : AppColors.fleetGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final mq = MediaQuery.of(context);
    final keyboardOpen = mq.viewInsets.bottom > 0;

    return Scaffold(
      backgroundColor: AppColors.surfaceContainerLowest,
      // Scaffold lifts the body above the keyboard; the pinned bar below
      // adds its own breathing room so the CTA never touches the keyboard.
      body: SafeArea(
        bottom: false,
        child: FadeTransition(
          opacity: _fade,
          child: SlideTransition(
            position: _slide,
            child: Column(
              children: [
                // ── Scrollable, vertically-centered content ──
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => FocusScope.of(context).unfocus(),
                    child: LayoutBuilder(
                      builder:
                          (context, c) => SingleChildScrollView(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            physics: const BouncingScrollPhysics(),
                            // FIX: tighter margins → more room for the logo.
                            padding: const EdgeInsets.fromLTRB(28, 4, 28, 12),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: c.maxHeight - 16,
                              ),
                              child: IntrinsicHeight(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    _buildHero(l, keyboardOpen),
                                    const SizedBox(height: 18),
                                    _buildPhoneField(l),
                                    _buildError(),
                                    const SizedBox(height: 16),
                                  ],
                                ),
                              ),
                            ),
                          ),
                    ),
                  ),
                ),
                // ── Pinned CTA — guaranteed gap from content & keyboard ──
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    28,
                    12, // ← never less than 12px between field area and button
                    28,
                    keyboardOpen ? 14 : math.max(mq.padding.bottom, 12) + 10,
                  ),
                  child: _NextButton(
                    label: l.t('common.next'),
                    enabled: _digits.isNotEmpty && !_isLoading,
                    loading: _isLoading,
                    onTap: _handleNext,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHero(AppLocalizations l, bool keyboardOpen) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: Column(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            width: keyboardOpen ? 150 : 230,
            height: keyboardOpen ? 75 : 115,
            child: Image.asset(
              'assets/images/transitoo_icon.png',
              fit: BoxFit.contain,
            ),
          ),
          SizedBox(height: keyboardOpen ? 10 : 16),
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 280),
            style: AppTypography.headlineLgMobile.copyWith(
              fontSize: keyboardOpen ? 20 : 24,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.3,
            ),
            child: Text(l.t('auth.phoneTitle'), textAlign: TextAlign.center),
          ),
          const SizedBox(height: 10),
          Text(
            l.t('auth.phoneSubtitle', {'appName': l.t('app.name')}),
            textAlign: TextAlign.center,
            style: AppTypography.bodySm.copyWith(
              color: AppColors.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPhoneField(AppLocalizations l) {
    final hasError = _error != null;
    final borderColor =
        hasError
            ? AppColors.error
            : _phoneFocus.hasFocus
            ? AppColors.fleetGreen
            : AppColors.outlineVariant;

    return AnimatedBuilder(
      animation: _shake,
      builder: (context, child) {
        final dx =
            math.sin(_shake.value * math.pi * 4) * 7 * (1 - _shake.value);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: AppColors.inputBackground,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: borderColor,
            width: (_phoneFocus.hasFocus || hasError) ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            // Country segment
            Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: _pickCountry,
                borderRadius: const BorderRadius.horizontal(
                  left: Radius.circular(14),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 18,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_country.flag, style: const TextStyle(fontSize: 20)),
                      const SizedBox(width: 6),
                      Text(
                        _country.dial,
                        style: AppTypography.bodyMd.copyWith(
                          fontWeight: FontWeight.w600,
                          color: AppColors.onSurface,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const Icon(
                        LucideIcons.chevron_down,
                        size: 14,
                        color: AppColors.outline,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Container(width: 1, height: 30, color: AppColors.outlineVariant),
            const SizedBox(width: 12),
            // National number
            Expanded(
              child: TextField(
                controller: _phoneController,
                focusNode: _phoneFocus,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.done,
                autofillHints: const [AutofillHints.telephoneNumberNational],
                inputFormatters: [_PhoneFormatter(_country.digits)],
                onSubmitted: (_) => _handleNext(),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                  setState(() {});
                },
                style: AppTypography.bodyMd.copyWith(
                  color: AppColors.onSurface,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                ),
                decoration: InputDecoration(
                  hintText: _country.example,
                  hintStyle: AppTypography.bodyMd.copyWith(
                    color: AppColors.outline,
                    fontWeight: FontWeight.w400,
                  ),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            if (_digits.isNotEmpty)
              GestureDetector(
                onTap: () {
                  _phoneController.clear();
                  setState(() => _error = null);
                },
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Icon(Icons.cancel, size: 18, color: AppColors.outline),
                ),
              )
            else
              const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }

  Widget _buildError() {
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child:
          _error == null
              ? const SizedBox(width: double.infinity)
              : Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    const Icon(
                      LucideIcons.triangle_alert,
                      size: 14,
                      color: AppColors.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _error!,
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.error,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
    );
  }
}

// ── Apple-style primary button: press-scale, animated enable, spinner ──
class _NextButton extends StatefulWidget {
  final String label;
  final bool enabled;
  final bool loading;
  final VoidCallback onTap;
  const _NextButton({
    required this.label,
    required this.enabled,
    required this.loading,
    required this.onTap,
  });
  @override
  State<_NextButton> createState() => _NextButtonState();
}

class _NextButtonState extends State<_NextButton> {
  bool _pressed = false;
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) => setState(() => _pressed = false),
      onTap:
          widget.enabled
              ? () {
                HapticFeedback.lightImpact();
                widget.onTap();
              }
              : null,
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          height: 54,
          decoration: BoxDecoration(
            color:
                widget.enabled
                    ? AppColors.deepNavy
                    : AppColors.outlineVariant.withOpacity(0.55),
            borderRadius: BorderRadius.circular(14),
            boxShadow:
                widget.enabled
                    ? [
                      BoxShadow(
                        color: AppColors.deepNavy.withOpacity(0.25),
                        blurRadius: 16,
                        offset: const Offset(0, 6),
                      ),
                    ]
                    : null,
          ),
          child: Center(
            child:
                widget.loading
                    ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                    : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          widget.label,
                          style: AppTypography.labelLg.copyWith(
                            color:
                                widget.enabled
                                    ? Colors.white
                                    : AppColors.outline,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (widget.enabled) ...[
                          const SizedBox(width: 8),
                          const Icon(
                            LucideIcons.arrow_right,
                            size: 16,
                            color: Colors.white,
                          ),
                        ],
                      ],
                    ),
          ),
        ),
      ),
    );
  }
}

// ── iOS-style country picker sheet ──
class _CountryPickerSheet extends StatefulWidget {
  final _Country selected;
  final String lang;
  const _CountryPickerSheet({required this.selected, required this.lang});
  @override
  State<_CountryPickerSheet> createState() => _CountryPickerSheetState();
}

class _CountryPickerSheetState extends State<_CountryPickerSheet> {
  final _search = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<_Country> get _filtered {
    if (_q.trim().isEmpty) return _countries;
    final q = _q.toLowerCase();
    return _countries
        .where(
          (c) =>
              c.en.toLowerCase().contains(q) ||
              c.fr.toLowerCase().contains(q) ||
              c.dial.contains(q),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final mq = MediaQuery.of(context);
    final title = (_strings[widget.lang] ?? _strings['en']!)['countryTitle']!;
    final list = _filtered;

    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: Container(
        height: mq.size.height * 0.72,
        decoration: const BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),
            Text(title, style: AppTypography.headlineMd.copyWith(fontSize: 18)),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _search,
                onChanged: (v) => setState(() => _q = v),
                style: AppTypography.bodyMd,
                decoration: InputDecoration(
                  hintText: l.t('common.search'),
                  hintStyle: AppTypography.bodyMd.copyWith(
                    color: AppColors.outline,
                  ),
                  prefixIcon: const Icon(
                    LucideIcons.search,
                    size: 18,
                    color: AppColors.outline,
                  ),
                  filled: true,
                  fillColor: AppColors.inputBackground,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child:
                  list.isEmpty
                      ? Center(
                        child: Text(
                          l.t('common.noResults'),
                          style: AppTypography.bodySm.copyWith(
                            color: AppColors.onSurfaceVariant,
                          ),
                        ),
                      )
                      : ListView.separated(
                        padding: EdgeInsets.only(
                          bottom: mq.padding.bottom + 16,
                          top: 4,
                        ),
                        itemCount: list.length,
                        separatorBuilder:
                            (_, __) => Divider(
                              height: 1,
                              indent: 56,
                              color: AppColors.outlineVariant.withOpacity(0.35),
                            ),
                        itemBuilder: (context, i) {
                          final c = list[i];
                          final selected =
                              c.dial == widget.selected.dial &&
                              c.en == widget.selected.en;
                          return InkWell(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              Navigator.of(context).pop(c);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 13,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    c.flag,
                                    style: const TextStyle(fontSize: 22),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      c.name(widget.lang),
                                      style: AppTypography.bodyMd.copyWith(
                                        fontWeight:
                                            selected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    c.dial,
                                    style: AppTypography.labelMd.copyWith(
                                      color: AppColors.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  if (selected)
                                    const Icon(
                                      Icons.check_circle,
                                      size: 20,
                                      color: AppColors.fleetGreen,
                                    )
                                  else
                                    const SizedBox(width: 20),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
            ),
          ],
        ),
      ),
    );
  }
}
