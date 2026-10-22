// lib/screens/profile_screen.dart

// Premium CLIENT PROFILE for transport/fleet booking app.
// High-end UX: layered surfaces, refined motion, avatar editing, booking history.
// Fully localized with Translations support.

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../core/localization/translations.dart';
import '../core/services/auth_service.dart';
import '../core/services/order_service.dart'; // ✅ CHANGED — added
import '../core/services/user_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../core/widgets/main_layout.dart';
import 'phone_number_screen.dart';

// ─── Models ─────────────────────────────────────────────────────────────

class DeliveryPreferences {
  String preferredTruckType;
  String preferredContact;
  String deliveryInstructions;
  bool needsLiftAssistance;
  bool fragileHandling;
  String furnitureNotes;

  DeliveryPreferences({
    this.preferredTruckType = 'Medium',
    this.preferredContact = 'Phone',
    this.deliveryInstructions = '',
    this.needsLiftAssistance = false,
    this.fragileHandling = true,
    this.furnitureNotes = '',
  });
}

// ─── Screen ─────────────────────────────────────────────────────────────

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with TickerProviderStateMixin {
  // ── Localization ──
  late Map<String, dynamic> _t;
  late Map<String, dynamic> _tCommon;
  late Map<String, dynamic> _tProfile;
  late Map<String, dynamic> _tNav;

  String _get(String key) {
    final parts = key.split('.');
    dynamic current = _t;
    for (final part in parts) {
      if (current is! Map || !current.containsKey(part)) return key;
      current = current[part];
    }
    return current?.toString() ?? key;
  }

  String _getProfile(String key) => _tProfile[key]?.toString() ?? key;
  String _getCommon(String key) => _tCommon[key]?.toString() ?? key;
  String _getNav(String key) => _tNav[key]?.toString() ?? key;

  // ── User Data ──
  String _userId = ''; // ✅ CHANGED — store user ID for order filtering
  String _firstName = '';
  String _lastName = '';
  String _username = '';
  String _email = '';
  String _phone = '';
  String? _avatarUrl;
  String? _bio;
  String _location = '';
  String _accountType = 'Personal';
  bool _isVerified = false;

  // ── Stats (real data from orders API) ──
  BookingStats _bookingStats = BookingStats.empty; // ✅ CHANGED
  bool _isLoadingStats = true; // ✅ CHANGED

  // ── UI State ──
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isUploadingAvatar = false;
  bool _notificationsEnabled = true;

  // ── Animation ──
  late AnimationController _pageController;
  late Animation<double> _fadeAnimation;
  late AnimationController _staggerController;
  late List<Animation<double>> _sectionAnimations;

  static const String _defaultAvatar = 'assets/images/default_avatar.webp';

  @override
  void initState() {
    super.initState();

    _pageController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _pageController,
      curve: Curves.easeOutQuart,
    );

    _staggerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );

    _sectionAnimations = List.generate(
      7,
      (index) => CurvedAnimation(
        parent: _staggerController,
        curve: Interval(
          index * 0.08,
          0.6 + (index * 0.06),
          curve: Curves.easeOutCubic,
        ),
      ),
    );

    _loadUserData();
  }

  // ✅ CHANGED — loads user first, then fetches real order stats
  Future<void> _loadUserData() async {
    setState(() => _isLoading = true);

    final result = await AuthService.getCurrentUser();
    if (result['success'] == true) {
      final user = result['data']['user'] as Map<String, dynamic>;
      if (mounted) {
        setState(() {
          _userId = user['id'] ?? ''; // ✅ CHANGED — capture user ID
          _firstName = user['first_name'] ?? '';
          _lastName = user['last_name'] ?? '';
          _username = user['username'] ?? '';
          _email = user['email'] ?? '';
          _phone = user['phone'] ?? '';
          _avatarUrl = user['avatar_url'];
          _bio = user['bio'];
          _isVerified = user['is_verified'] == 1 || user['is_verified'] == true;
          _location = user['location'] ?? '';
          _accountType = user['account_type'] ?? 'Personal';
          final ms = user['member_since'];
          _isLoading = false;
        });

        _pageController.forward();
        _staggerController.forward();

        // ✅ CHANGED — fetch real booking stats after user loads
        _loadBookingStats();
      }
    } else {
      final firstName = await UserService.getFirstName();
      final lastName = await UserService.getLastName();
      final email = await UserService.getEmail();
      final phone = await UserService.getPhone();
      final avatar = await UserService.getAvatarUrl();
      final bio = await UserService.getBio();
      final verified = await UserService.isVerified();
      final userId = (await UserService.getUser())?['id'] as String?;

      if (mounted) {
        setState(() {
          _userId = userId ?? '';
          _firstName = firstName ?? '';
          _lastName = lastName ?? '';
          _email = email ?? '';
          _phone = phone ?? '';
          _avatarUrl = avatar;
          _bio = bio;
          _isVerified = verified;
          _isLoading = false;
        });

        _pageController.forward();
        _staggerController.forward();

        // ✅ CHANGED — fetch real booking stats from cached user
        if (_userId.isNotEmpty) _loadBookingStats();
      }
    }
  }

  // ✅ CHANGED — new method to fetch real order stats
  Future<void> _loadBookingStats() async {
    if (_userId.isEmpty) {
      print('[ProfileScreen] No user ID — cannot fetch orders');
      if (mounted) setState(() => _isLoadingStats = false);
      return;
    }

    setState(() => _isLoadingStats = true);

    final stats = await OrderService.getBookingStatsForUser(_userId);

    if (mounted) {
      setState(() {
        _bookingStats = stats;
        _isLoadingStats = false;
      });
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    _staggerController.dispose();
    super.dispose();
  }

  String get _fullName {
    final parts = [_firstName, _lastName].where((s) => s.isNotEmpty).toList();
    return parts.isEmpty ? _getProfile('client') : parts.join(' ');
  }


  void _showComingSoon(String feature) {
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$feature ${_getCommon('comingSoon')}'),
        backgroundColor: AppColors.deepNavy,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  // ─── Avatar Handling ────────────────────────────────────────────────────

  Future<void> _handleAvatarEdit() async {
    HapticFeedback.mediumImpact();

    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder:
          (context) =>
              _AvatarSourceSheet(tProfile: _tProfile, tCommon: _tCommon),
    );

    if (source == null) return;

    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: source,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );

    if (picked == null || !mounted) return;

    setState(() => _isUploadingAvatar = true);

    await Future.delayed(const Duration(seconds: 1));

    final result = await AuthService.updateProfileWithAvatar(
      fields: {},
      avatarFile: File(picked.path),
    );

    setState(() => _isUploadingAvatar = false);

    if (!mounted) return;

    if (result['success'] == true) {
      setState(() => _avatarUrl = result['data']?['user']?['avatar_url']);
      _showSnackBar(_getProfile('avatarUpdated'), isError: false);
    } else {
      _showSnackBar(
        result['message'] ?? _getProfile('uploadFailed'),
        isError: true,
      );
    }
  }

  // ─── Profile Edit ───────────────────────────────────────────────────────

  Future<void> _showEditProfileSheet() async {
    final firstNameCtrl = TextEditingController(text: _firstName);
    final lastNameCtrl = TextEditingController(text: _lastName);
    final usernameCtrl = TextEditingController(text: _username);
    final emailCtrl = TextEditingController(text: _email);
    final phoneCtrl = TextEditingController(text: _phone);
    final locationCtrl = TextEditingController(text: _location);
    final bioCtrl = TextEditingController(text: _bio ?? '');
    final businessCtrl = TextEditingController(
      text: _accountType == 'Business' ? _accountType : '',
    );

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AnimatedPadding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              child: Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: AppColors.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withOpacity(0.12),
                      blurRadius: 40,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.outlineVariant,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        _getProfile('editProfile'),
                        style: AppTypography.headlineLg.copyWith(fontSize: 22),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _getProfile('editProfileSubtitle'),
                        style: AppTypography.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 24),
                      _buildEditField(_getProfile('firstName'), firstNameCtrl),
                      const SizedBox(height: 12),
                      _buildEditField(_getProfile('lastName'), lastNameCtrl),
                      const SizedBox(height: 12),
                      _buildEditField(
                        _getProfile('email'),
                        emailCtrl,
                        keyboardType: TextInputType.emailAddress,
                      ),
                      const SizedBox(height: 12),
                      _buildEditField(
                        _getProfile('phone'),
                        phoneCtrl,
                        keyboardType: TextInputType.phone,
                      ),
                      const SizedBox(height: 12),
                      _buildEditField(_getProfile('bio'), bioCtrl, maxLines: 3),
                      const SizedBox(height: 12),
                      _buildEditField(
                        _getProfile('businessName'),
                        businessCtrl,
                      ),
                      const SizedBox(height: 28),
                      SizedBox(
                        width: double.infinity,
                        height: 56,
                        child: ElevatedButton(
                          onPressed:
                              _isSaving
                                  ? null
                                  : () async {
                                    setModalState(() => _isSaving = true);
                                    final fields = <String, String>{
                                      'first_name': firstNameCtrl.text.trim(),
                                      'last_name': lastNameCtrl.text.trim(),
                                      'username': usernameCtrl.text.trim(),
                                      if (emailCtrl.text.trim().isNotEmpty)
                                        'email': emailCtrl.text.trim(),
                                      if (phoneCtrl.text.trim().isNotEmpty)
                                        'phone': phoneCtrl.text.trim(),
                                      if (locationCtrl.text.trim().isNotEmpty)
                                        'location': locationCtrl.text.trim(),
                                      if (bioCtrl.text.trim().isNotEmpty)
                                        'bio': bioCtrl.text.trim(),
                                      if (businessCtrl.text.trim().isNotEmpty)
                                        'account_type': 'Business',
                                    };

                                    final result =
                                        await AuthService.updateProfileWithAvatar(
                                          fields: fields,
                                        );

                                    setModalState(() => _isSaving = false);

                                    if (result['success'] == true) {
                                      Navigator.pop(context);
                                      await _loadUserData();
                                      _showSnackBar(
                                        _getProfile('profileUpdated'),
                                        isError: false,
                                      );
                                    } else {
                                      _showSnackBar(
                                        result['message'] ??
                                            _getProfile('updateFailed'),
                                        isError: true,
                                      );
                                    }
                                  },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.fleetGreen,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child:
                              _isSaving
                                  ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.white,
                                    ),
                                  )
                                  : Text(
                                    _getProfile('saveChanges'),
                                    style: AppTypography.labelLg.copyWith(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildEditField(
    String label,
    TextEditingController controller, {
    TextInputType keyboardType = TextInputType.text,
    int maxLines = 1,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTypography.labelLg.copyWith(
            color: AppColors.onSurfaceVariant,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          maxLines: maxLines,
          style: AppTypography.bodyMd.copyWith(color: AppColors.onSurface),
          decoration: InputDecoration(
            filled: true,
            fillColor: AppColors.inputBackground,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 14,
            ),
          ),
        ),
      ],
    );
  }

  // ─── Logout ─────────────────────────────────────────────────────────────

  Future<void> _handleLogout() async {
    HapticFeedback.mediumImpact();

    final confirmed = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: Text(
              _getProfile('signOutTitle'),
              style: AppTypography.headlineMd.copyWith(fontSize: 20),
            ),
            content: Text(
              _getProfile('signOutConfirm'),
              style: AppTypography.bodyMd,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(
                  _getCommon('cancel'),
                  style: AppTypography.labelLg.copyWith(
                    color: AppColors.outline,
                  ),
                ),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(context).pop(true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.error,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(_getProfile('signOut')),
              ),
            ],
          ),
    );

    if (confirmed == true) {
      await AuthService.logout();
      if (mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const PhoneNumberScreen()),
          (route) => false,
        );
      }
    }
  }

  // ─── Snackbar ───────────────────────────────────────────────────────────

  void _showSnackBar(String message, {required bool isError}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : AppColors.fleetGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  // ─── Format Helpers ────────────────────────────────────────────────────

  /// Formats a price like 25799.00 → "25,799 XAF"
  String _formatPrice(double price) {
    final parts = price.toStringAsFixed(0).split('');
    final buffer = StringBuffer();
    int count = 0;
    for (int i = parts.length - 1; i >= 0; i--) {
      if (count > 0 && count % 3 == 0) buffer.write(',');
      buffer.write(parts[i]);
      count++;
    }
    return '${buffer.toString().split('').reversed.join()} XAF';
  }

  /// Formats distance like 2.335 → "2.3 km"
  String _formatDistance(double km) => '${km.toStringAsFixed(1)} km';

  // ─── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    _t = Translations.getTranslations(locale);
    _tProfile = _t['profile'] as Map<String, dynamic>? ?? {};
    _tCommon = _t['common'] as Map<String, dynamic>? ?? {};
    _tNav = _t['navigation'] as Map<String, dynamic>? ?? {};

    return MainLayout(
      backgroundColor: AppColors.background,
      showTopBar: true,
      showTopBarAvatar: false, // ← ADDED: hides avatar on top bar only
      title: _getProfile('title'),
      drawerUserName: _fullName,
      drawerGreeting:
          _isVerified
              ? _getProfile('verifiedClientShort')
              : _getProfile('clientProfile'),
      avatarUrl: _avatarUrl,
      actions: const [], // ← CHANGED: removed notification bell
      body: _isLoading ? _buildSkeleton() : _buildContent(),
    );
  }

  // ─── Skeleton Loading ───────────────────────────────────────────────────

  Widget _buildSkeleton() {
    return SafeArea(
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          children: [
            const SizedBox(height: 24),
            _SkeletonCircle(size: 100),
            const SizedBox(height: 16),
            _SkeletonBox(width: 160, height: 24, radius: 8),
            const SizedBox(height: 8),
            _SkeletonBox(width: 120, height: 16, radius: 6),
            const SizedBox(height: 24),
            _SkeletonBox(width: double.infinity, height: 120, radius: 20),
            const SizedBox(height: 16),
            _SkeletonBox(width: double.infinity, height: 200, radius: 20),
            const SizedBox(height: 16),
            _SkeletonBox(width: double.infinity, height: 160, radius: 20),
          ],
        ),
      ),
    );
  }

  // ─── Main Content ───────────────────────────────────────────────────────

  Widget _buildContent() {
    return SafeArea(
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: RefreshIndicator(
          onRefresh: () async {
            await _loadUserData();
            // Stats are loaded inside _loadUserData → _loadBookingStats
          },
          color: AppColors.fleetGreen,
          backgroundColor: AppColors.surfaceContainerLowest,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth > 600;

              return SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.symmetric(
                  horizontal: isWide ? 32 : 20,
                  vertical: 16,
                ),
                child:
                    isWide
                        ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 2,
                              child: Column(
                                children: [
                                  _buildHeroCard(),
                                  const SizedBox(height: 20),
                                  _buildBookingStats(), // ✅ CHANGED — real data
                                ],
                              ),
                            ),
                            const SizedBox(width: 24),
                            Expanded(
                              flex: 3,
                              child: Column(
                                children: [
                                  _buildAccountSection(),
                                  const SizedBox(height: 20),
                                  _buildSecuritySection(),
                                  const SizedBox(height: 20),
                                  _buildRecentOrders(), // ✅ CHANGED — new section
                                  const SizedBox(height: 20),
                                  _buildSupportSection(),
                                  const SizedBox(height: 24),
                                  _buildLogoutButton(),
                                  const SizedBox(height: 32),
                                ],
                              ),
                            ),
                          ],
                        )
                        : Column(
                          children: [
                            _buildHeroCard(),
                            const SizedBox(height: 20),
                            _buildBookingStats(), // ✅ CHANGED — real data
                            const SizedBox(height: 20),
                            _buildAccountSection(),
                            const SizedBox(height: 20),
                            _buildRecentOrders(), // ✅ CHANGED — new section
                            const SizedBox(height: 20),
                            _buildSupportSection(),
                            const SizedBox(height: 24),
                            _buildLogoutButton(),
                            const SizedBox(height: 32),
                          ],
                        ),
              );
            },
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // HERO CARD (unchanged)
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildHeroCard() {
    return AnimatedBuilder(
      animation: _sectionAnimations[0],
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, 20 * (1 - _sectionAnimations[0].value)),
          child: Opacity(opacity: _sectionAnimations[0].value, child: child),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [AppColors.deepNavy, AppColors.primaryContainer],
          ),
          borderRadius: BorderRadius.circular(28),
          boxShadow: [
            BoxShadow(
              color: AppColors.deepNavy.withOpacity(0.25),
              blurRadius: 32,
              offset: const Offset(0, 16),
            ),
          ],
        ),
        child: Column(
          children: [
            // Avatar
            Stack(
              alignment: Alignment.bottomRight,
              children: [
                Container(
                  width: 100,
                  height: 100,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withOpacity(0.3),
                      width: 3,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.2),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ClipOval(
                    child:
                        _isUploadingAvatar
                            ? Container(
                              color: AppColors.surfaceContainerHigh,
                              child: const Center(
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2.5,
                                ),
                              ),
                            )
                            : Image(
                              image:
                                  _avatarUrl != null && _avatarUrl!.isNotEmpty
                                      ? NetworkImage(_avatarUrl!)
                                      : const AssetImage(_defaultAvatar)
                                          as ImageProvider,
                              fit: BoxFit.cover,
                              errorBuilder:
                                  (_, __, ___) => Image.asset(
                                    _defaultAvatar,
                                    fit: BoxFit.cover,
                                  ),
                            ),
                  ),
                ),
                GestureDetector(
                  onTap: _handleAvatarEdit,
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.fleetGreen,
                      border: Border.all(color: Colors.white, width: 2.5),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.fleetGreen.withOpacity(0.4),
                          blurRadius: 8,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: const Icon(
                      LucideIcons.camera,
                      color: Colors.white,
                      size: 16,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              _fullName,
              style: AppTypography.headlineLg.copyWith(
                color: Colors.white,
                fontSize: 22,
              ),
              textAlign: TextAlign.center,
            ),
            if (_username.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                '@$_username',
                style: AppTypography.bodySm.copyWith(
                  color: Colors.white.withOpacity(0.7),
                ),
              ),
            ],
            const SizedBox(height: 16),
            if (_bio != null && _bio!.isNotEmpty)
              Text(
                _bio!,
                style: AppTypography.bodySm.copyWith(
                  color: Colors.white.withOpacity(0.8),
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                if (_email.isNotEmpty)
                  _buildContactChip(LucideIcons.mail, _email),
                if (_phone.isNotEmpty)
                  _buildContactChip(LucideIcons.phone, _phone),
                if (_location.isNotEmpty)
                  _buildContactChip(LucideIcons.map_pin, _location),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContactChip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withOpacity(0.15)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white.withOpacity(0.8)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              style: AppTypography.labelMd.copyWith(
                color: Colors.white.withOpacity(0.9),
                fontSize: 12,
              ),
              maxLines: 1, // ✅ ADD maxLines
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // ✅ BOOKING STATS — REAL DATA FROM ORDERS API
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildBookingStats() {
    return AnimatedBuilder(
      animation: _sectionAnimations[1],
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, 20 * (1 - _sectionAnimations[1].value)),
          child: Opacity(opacity: _sectionAnimations[1].value, child: child),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.outlineVariant.withOpacity(0.3)),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withOpacity(0.04),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _getProfile('bookingSummary'),
                  style: AppTypography.headlineMd.copyWith(fontSize: 18),
                ),
                // if (!_isLoadingStats && _bookingStats.total > 0)
                //   GestureDetector(
                //     onTap: () {
                //       HapticFeedback.lightImpact();
                //       _loadBookingStats(); // Pull-to-refresh stats
                //     },
                //     child: Container(
                //       padding: const EdgeInsets.symmetric(
                //         horizontal: 12,
                //         vertical: 6,
                //       ),
                //       decoration: BoxDecoration(
                //         color: AppColors.fleetGreen.withOpacity(0.1),
                //         borderRadius: BorderRadius.circular(20),
                //       ),
                //       child: Row(
                //         mainAxisSize: MainAxisSize.min,
                //         children: [
                //           Text(
                //             _formatPrice(_bookingStats.totalSpent),
                //             style: AppTypography.labelMd.copyWith(
                //               color: AppColors.fleetGreen,
                //               fontWeight: FontWeight.w700,
                //               fontSize: 11,
                //             ),
                //           ),
                //         ],
                //       ),
                //     ),
                //   ),
              ],
            ),
            const SizedBox(height: 20),

            // Stats grid — shows skeleton while loading
            if (_isLoadingStats) _buildStatsSkeleton() else _buildStatsGrid(),
          ],
        ),
      ),
    );
  }

  /// Skeleton placeholder while orders are being fetched.
  Widget _buildStatsSkeleton() {
    return Row(
      children: List.generate(
        4,
        (_) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
            child: Column(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.surfaceContainer,
                  ),
                ),
                const SizedBox(height: 10),
                Container(
                  width: 28,
                  height: 20,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  width: 48,
                  height: 12,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainer,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The four-stat grid with real data.
  Widget _buildStatsGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 260;
        final stats = [
          _buildStatItem(
            icon: LucideIcons.package,
            value: '${_bookingStats.total}',
            label: _getProfile('total'),
            color: AppColors.deepNavy,
          ),
          _buildStatItem(
            icon: LucideIcons.circle_check,
            value: '${_bookingStats.completed}',
            label: _getProfile('completedCount'),
            color: AppColors.fleetGreen,
          ),
          _buildStatItem(
            icon: LucideIcons.clock,
            value: '${_bookingStats.active}',
            label: _getProfile('activeCount'),
            color: AppColors.navOrange,
          ),
          _buildStatItem(
            icon: LucideIcons.circle,
            value: '${_bookingStats.cancelled}',
            label: _getProfile('cancelledCount'),
            color: AppColors.error,
          ),
        ];

        if (isNarrow) {
          return Column(
            children: [
              Row(
                children: [
                  Expanded(child: stats[0]),
                  Expanded(child: stats[1]),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: stats[2]),
                  Expanded(child: stats[3]),
                ],
              ),
            ],
          );
        }

        return Row(children: stats.map((s) => Expanded(child: s)).toList());
      },
    );
  }

  Widget _buildStatItem({
    required IconData icon,
    required String value,
    required String label,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: Column(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withOpacity(0.1),
            ),
            child: Icon(icon, size: 20, color: color),
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: AppTypography.headlineMd.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: AppColors.onSurface,
            ),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: AppTypography.labelMd.copyWith(
              color: AppColors.onSurfaceVariant,
              fontSize: 11,
            ),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // ✅ RECENT ORDERS — NEW SECTION
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildRecentOrders() {
    if (_isLoadingStats || _bookingStats.recentOrders.isEmpty) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: _sectionAnimations[2],
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, 20 * (1 - _sectionAnimations[2].value)),
          child: Opacity(opacity: _sectionAnimations[2].value, child: child),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.outlineVariant.withOpacity(0.3)),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withOpacity(0.04),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.deepNavy.withOpacity(0.08),
                  ),
                  child: Icon(
                    LucideIcons.clock,
                    size: 18,
                    color: AppColors.deepNavy,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  _getProfile('recentOrders') ?? 'Recent Orders',
                  style: AppTypography.headlineMd.copyWith(fontSize: 17),
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Divider(height: 1, color: Color(0xFFE5EEFF)),
            const SizedBox(height: 8),
            ...List.generate(_bookingStats.recentOrders.length, (i) {
              final order = _bookingStats.recentOrders[i];
              return _buildOrderRow(
                order,
                i == _bookingStats.recentOrders.length - 1,
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildOrderRow(Order order, bool isLast) {
    // Status badge config
    final bool isActive = order.isActive;
    final bool isCancelled = order.isCancelled;
    final Color statusColor =
        isCancelled
            ? AppColors.error
            : isActive
            ? AppColors.navOrange
            : AppColors.fleetGreen;
    final IconData statusIcon =
        isCancelled
            ? LucideIcons.circle
            : isActive
            ? LucideIcons.clock
            : LucideIcons.circle_check;
    final String statusLabel = _formatOrderStatus(order.status);

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border:
            isLast
                ? null
                : Border(
                  bottom: BorderSide(
                    color: AppColors.outlineVariant.withOpacity(0.15),
                  ),
                ),
      ),
      child: Row(
        children: [
          // Status icon
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: statusColor.withOpacity(0.1),
            ),
            child: Icon(statusIcon, size: 18, color: statusColor),
          ),
          const SizedBox(width: 14),

          // Order info
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Order #${order.id.substring(0, 8).toUpperCase()}',
                  style: AppTypography.bodyMd.copyWith(
                    fontWeight: FontWeight.w600,
                    color: AppColors.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  '${_formatDistance(order.distanceKm)}  ·  ${_formatPrice(order.price)}',
                  style: AppTypography.labelMd.copyWith(
                    color: AppColors.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 8),

          // Status badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: statusColor.withOpacity(0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              statusLabel,
              style: AppTypography.labelMd.copyWith(
                color: statusColor,
                fontWeight: FontWeight.w700,
                fontSize: 10,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Translates raw API status strings into human-readable labels.
  String _formatOrderStatus(String status) {
    switch (status) {
      case 'SEARCHING_DRIVER':
        return 'Searching';
      case 'DRIVER_ASSIGNED':
        return 'Assigned';
      case 'IN_PROGRESS':
      case 'IN_TRANSIT':
        return 'In Transit';
      case 'COMPLETED':
      case 'DELIVERED':
        return 'Completed';
      case 'CANCELLED':
        return 'Cancelled';
      default:
        return status.replaceAll('_', ' ');
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  // ACCOUNT SECTION
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildAccountSection() {
    return AnimatedBuilder(
      animation: _sectionAnimations[3],
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, 20 * (1 - _sectionAnimations[3].value)),
          child: Opacity(opacity: _sectionAnimations[3].value, child: child),
        );
      },
      child: _buildSectionCard(
        title: _getProfile('accountDetails'),
        icon: LucideIcons.user,
        action: _buildSectionAction(
          _getCommon('edit'),
          () => _showEditProfileSheet(),
        ),
        children: [
          _buildDetailRow(
            icon: LucideIcons.user,
            label: _getProfile('fullName'),
            value: _fullName,
          ),
          _buildDetailRow(
            icon: LucideIcons.mail,
            label: _getProfile('email'),
            value: _email.isNotEmpty ? _email : _getCommon('notSet'),
          ),
          _buildDetailRow(
            icon: LucideIcons.phone,
            label: _getProfile('phone'),
            value: _phone.isNotEmpty ? _phone : _getCommon('notSet'),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // SECURITY SECTION
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildSecuritySection() {
    return AnimatedBuilder(
      animation: _sectionAnimations[5],
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, 20 * (1 - _sectionAnimations[5].value)),
          child: Opacity(opacity: _sectionAnimations[5].value, child: child),
        );
      },
      child: _buildSectionCard(
        title: _getProfile('security'),
        icon: LucideIcons.shield,
        children: [
          _buildActionRow(
            icon: LucideIcons.lock,
            iconColor: AppColors.deepNavy,
            title: _getProfile('changePassword'),
            onTap: () => _showComingSoon(_getProfile('changePassword')),
          ),
          _buildActionRow(
            icon: LucideIcons.bell,
            iconColor: AppColors.navOrange,
            title: _getProfile('notifications'),
            trailing: Switch(
              value: _notificationsEnabled,
              onChanged: (v) => setState(() => _notificationsEnabled = v),
              activeColor: AppColors.fleetGreen,
              activeTrackColor: AppColors.fleetGreen.withOpacity(0.3),
            ),
          ),
          _buildActionRow(
            icon: LucideIcons.eye,
            iconColor: AppColors.fleetGreen,
            title: _getProfile('privacySettings'),
            onTap: () => _showComingSoon(_getProfile('privacySettings')),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // SUPPORT SECTION
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildSupportSection() {
    return AnimatedBuilder(
      animation: _sectionAnimations[6],
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, 20 * (1 - _sectionAnimations[6].value)),
          child: Opacity(opacity: _sectionAnimations[6].value, child: child),
        );
      },
      child: _buildSectionCard(
        title: _getProfile('support'),
        icon: LucideIcons.life_buoy,
        children: [
          _buildActionRow(
            icon: LucideIcons.info,
            iconColor: AppColors.navOrange,
            title: _getProfile('helpCenter'),
            onTap: () => _showComingSoon(_getProfile('helpCenter')),
          ),
          _buildActionRow(
            icon: LucideIcons.message_square,
            iconColor: AppColors.deepNavy,
            title: _getProfile('contactSupport'),
            onTap: () => _showComingSoon(_getProfile('contactSupport')),
          ),
          _buildActionRow(
            icon: LucideIcons.file_text,
            iconColor: AppColors.fleetGreen,
            title: _getProfile('termsOfService'),
            onTap: () => _showComingSoon(_getProfile('termsOfService')),
          ),
          _buildActionRow(
            icon: LucideIcons.lock,
            iconColor: AppColors.deepNavy,
            title: _getProfile('privacyPolicy'),
            onTap: () => _showComingSoon(_getProfile('privacyPolicy')),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // LOGOUT BUTTON
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildLogoutButton() {
    return AnimatedBuilder(
      animation: _sectionAnimations[6],
      builder: (context, child) {
        return Transform.translate(
          offset: Offset(0, 20 * (1 - _sectionAnimations[6].value)),
          child: Opacity(opacity: _sectionAnimations[6].value, child: child),
        );
      },
      child: GestureDetector(
        onTap: _handleLogout,
        child: Container(
          width: double.infinity,
          height: 56,
          decoration: BoxDecoration(
            color: AppColors.error.withOpacity(0.08),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.error.withOpacity(0.2)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(LucideIcons.log_out, color: AppColors.error, size: 20),
              const SizedBox(width: 10),
              Text(
                _getProfile('signOut'),
                style: AppTypography.labelLg.copyWith(
                  color: AppColors.error,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  // REUSABLE SECTION COMPONENTS
  // ═══════════════════════════════════════════════════════════════════════

  Widget _buildSectionCard({
    required String title,
    required IconData icon,
    Widget? action,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.outlineVariant.withOpacity(0.25)),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withOpacity(0.03),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ✅ AFTER — wrap title in Expanded + Flexible so it shrinks instead of overflowing
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.deepNavy.withOpacity(0.08),
                      ),
                      child: Icon(icon, size: 18, color: AppColors.deepNavy),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Text(
                        title,
                        style: AppTypography.headlineMd.copyWith(fontSize: 17),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              if (action != null) action,
            ],
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: Color(0xFFE5EEFF)),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }

  Widget _buildSectionAction(String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: AppColors.fleetGreen.withOpacity(0.1),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: AppTypography.labelMd.copyWith(
            color: AppColors.fleetGreen,
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
      ),
    );
  }

  Widget _buildDetailRow({
    required IconData icon,
    required String label,
    required String value,
    Color? valueColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.surfaceContainerLow,
            ),
            child: Icon(icon, size: 16, color: AppColors.onSurfaceVariant),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: AppTypography.labelMd.copyWith(
                    color: AppColors.outline,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: AppTypography.bodyMd.copyWith(
                    fontWeight: FontWeight.w600,
                    color: valueColor ?? AppColors.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionRow({
    required IconData icon,
    required Color iconColor,
    required String title,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: iconColor.withOpacity(0.1),
              ),
              child: Icon(icon, size: 18, color: iconColor),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                title,
                style: AppTypography.labelLg.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            trailing ??
                Icon(
                  LucideIcons.chevron_right,
                  size: 18,
                  color: AppColors.outline,
                ),
          ],
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════
// AVATAR SOURCE SHEET (unchanged)
// ═════════════════════════════════════════════════════════════════════════

class _AvatarSourceSheet extends StatelessWidget {
  final Map<String, dynamic> tProfile;
  final Map<String, dynamic> tCommon;

  const _AvatarSourceSheet({required this.tProfile, required this.tCommon});

  String _getProfile(String key) => tProfile[key]?.toString() ?? key;
  String _getCommon(String key) => tCommon[key]?.toString() ?? key;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withOpacity(0.15),
            blurRadius: 40,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppColors.outlineVariant,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            _getProfile('updatePhoto'),
            style: AppTypography.headlineMd.copyWith(fontSize: 20),
          ),
          const SizedBox(height: 8),
          Text(
            _getProfile('photoSubtitle'),
            style: AppTypography.bodySm.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          _buildSourceOption(
            context,
            icon: LucideIcons.camera,
            label: _getProfile('takePhoto'),
            color: AppColors.deepNavy,
            source: ImageSource.camera,
          ),
          const SizedBox(height: 8),
          _buildSourceOption(
            context,
            icon: LucideIcons.image,
            label: _getProfile('chooseGallery'),
            color: AppColors.fleetGreen,
            source: ImageSource.gallery,
          ),
          const SizedBox(height: 8),
          _buildSourceOption(
            context,
            icon: LucideIcons.trash,
            label: _getProfile('removePhoto'),
            color: AppColors.error,
            source: null,
          ),
        ],
      ),
    );
  }

  Widget _buildSourceOption(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Color color,
    required ImageSource? source,
  }) {
    return GestureDetector(
      onTap: () {
        if (source != null) {
          Navigator.pop(context, source);
        } else {
          Navigator.pop(context);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withOpacity(0.15)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withOpacity(0.12),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 16),
            Text(
              label,
              style: AppTypography.labelLg.copyWith(
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Spacer(),
            Icon(LucideIcons.chevron_right, color: AppColors.outline, size: 18),
          ],
        ),
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════
// SKELETON WIDGETS (unchanged)
// ═════════════════════════════════════════════════════════════════════════

class _SkeletonBox extends StatelessWidget {
  final double width;
  final double height;
  final double radius;

  const _SkeletonBox({
    required this.width,
    required this.height,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surfaceContainer,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

class _SkeletonCircle extends StatelessWidget {
  final double size;

  const _SkeletonCircle({required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.surfaceContainer,
        shape: BoxShape.circle,
      ),
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════
// EXTENSIONS (unchanged)
// ═════════════════════════════════════════════════════════════════════════

extension StringExtension on String {
  String capitalize() {
    if (isEmpty) return this;
    return '${this[0].toUpperCase()}${substring(1)}';
  }
}
