// lib/screens/profile_setup_screen.dart
// WhatsApp-style "Profile Info" screen for first-time users.
// UPDATED:
//  - Username field REMOVED.
//  - Phone is the VERIFIED login identity (from the OTP flow) → shown
//    read-only, never re-sent (editing it here would overwrite the
//    verified number with an unverified one).
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../core/localization/app_localizations.dart';
import '../core/services/auth_service.dart';
import '../core/services/user_service.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_typography.dart';
import '../core/widgets/custom_button.dart';
import 'home_screen.dart';

class ProfileSetupScreen extends StatefulWidget {
  const ProfileSetupScreen({super.key});

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen>
    with SingleTickerProviderStateMixin {
  final _firstNameController = TextEditingController();

  File? _avatarFile;
  String? _avatarUrl;
  String? _verifiedPhone;
  bool _isLoading = false;

  static const String _defaultAvatar = 'assets/images/default_avatar.webp';

  late AnimationController _animController;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOut,
    );
    _animController.forward();
    _loadVerifiedPhone();
  }

  Future<void> _loadVerifiedPhone() async {
    final phone = await UserService.getPhone();
    if (mounted) {
      setState(() => _verifiedPhone = phone);
    }
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _animController.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final picked = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );
    if (picked != null && mounted) {
      setState(() {
        _avatarFile = File(picked.path);
        _avatarUrl = null;
      });
    }
  }

  Future<void> _handleSave() async {
    final l = AppLocalizations.of(context);
    final firstName = _firstNameController.text.trim();

    if (firstName.isEmpty) {
      _showSnackBar('${l.t('profile.firstName')} *', isError: true);
      return;
    }

    setState(() => _isLoading = true);

    // Only the display name is sent — the phone is already stored &
    // verified server-side by the OTP flow. Username is deprecated.
    final fields = <String, String>{
      'first_name': firstName,
    };

    final result = await AuthService.updateProfileWithAvatar(
      fields: fields,
      avatarFile: _avatarFile,
    );
    setState(() => _isLoading = false);

    if (!mounted) return;

    if (result['success'] == true) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const HomeScreen()),
        (route) => false,
      );
    } else {
      _showSnackBar(
        result['message'] ?? l.t('profile.saveProfileError'),
        isError: true,
      );
    }
  }

  void _showSnackBar(String message, {required bool isError}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.error : AppColors.fleetGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  ImageProvider _getAvatarImage() {
    if (_avatarFile != null) {
      return FileImage(_avatarFile!);
    }
    if (_avatarUrl != null) {
      return NetworkImage(_avatarUrl!);
    }
    return const AssetImage(_defaultAvatar);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: AppColors.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Text(
          l.t('profile.setupTitle'),
          style: AppTypography.bodyMd.copyWith(
            fontWeight: FontWeight.w700,
            color: AppColors.onSurface,
          ),
        ),
      ),
      body: SafeArea(
        child: FadeTransition(
          opacity: _fadeAnimation,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(height: 24),
                Text(
                  l.t('profile.setupSubtitle'),
                  textAlign: TextAlign.center,
                  style: AppTypography.bodyMd.copyWith(
                    color: AppColors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 32),
                GestureDetector(
                  onTap: _pickImage,
                  child: Stack(
                    alignment: Alignment.bottomRight,
                    children: [
                      Container(
                        width: 120,
                        height: 120,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.surfaceContainerHigh,
                          image: DecorationImage(
                            image: _getAvatarImage(),
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppColors.fleetGreen,
                          border: Border.all(
                            color: AppColors.surfaceContainerLowest,
                            width: 3,
                          ),
                        ),
                        child: const Icon(
                          LucideIcons.camera,
                          color: Colors.white,
                          size: 18,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l.t('profile.addPhoto'),
                  style: AppTypography.bodySm.copyWith(
                    color: AppColors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 40),

                // First name (required)
                _buildLabel('${l.t('profile.firstName')} *'),
                const SizedBox(height: 8),
                _buildTextField(
                  controller: _firstNameController,
                  hint: l.t('profile.firstNameHint'),
                  icon: LucideIcons.user,
                ),
                const SizedBox(height: 20),

                // Verified phone (read-only — it IS the login identity)
                // if (_verifiedPhone != null && _verifiedPhone!.isNotEmpty) ...[
                //   _buildLabel(l.t('profile.phone')),
                //   const SizedBox(height: 8),
                //   Container(
                //     padding: const EdgeInsets.symmetric(
                //       horizontal: 16,
                //       vertical: 16,
                //     ),
                //     decoration: BoxDecoration(
                //       color: AppColors.inputBackground,
                //       borderRadius: BorderRadius.circular(12),
                //       border: Border.all(color: AppColors.outlineVariant),
                //     ),
                //     child: Row(
                //       children: [
                //         const Icon(
                //           LucideIcons.phone,
                //           color: AppColors.outline,
                //           size: 20,
                //         ),
                //         const SizedBox(width: 12),
                //         Expanded(
                //           child: Text(
                //             _verifiedPhone!,
                //             style: AppTypography.bodyMd.copyWith(
                //               color: AppColors.onSurface,
                //               fontWeight: FontWeight.w600,
                //             ),
                //           ),
                //         ),
                //         Container(
                //           padding: const EdgeInsets.symmetric(
                //             horizontal: 10,
                //             vertical: 4,
                //           ),
                //           decoration: BoxDecoration(
                //             color: AppColors.fleetGreen.withOpacity(0.12),
                //             borderRadius: BorderRadius.circular(20),
                //           ),
                //           child: Row(
                //             mainAxisSize: MainAxisSize.min,
                //             children: [
                //               const Icon(
                //                 LucideIcons.circle_check,
                //                 size: 13,
                //                 color: AppColors.fleetGreen,
                //               ),
                //               const SizedBox(width: 4),
                //               Text(
                //                 l.t('common.verified'),
                //                 style: AppTypography.labelMd.copyWith(
                //                   color: AppColors.fleetGreen,
                //                   fontWeight: FontWeight.w700,
                //                   fontSize: 11,
                //                 ),
                //               ),
                //             ],
                //           ),
                //         ),
                //       ],
                //     ),
                //   ),
                //   const SizedBox(height: 40),
                // ] else
                CustomButton(
                  text: l.t('common.done'),
                  onPressed: _handleSave,
                  isLoading: _isLoading,
                ),
                const SizedBox(height: 32),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLabel(String text) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        text,
        style: AppTypography.labelLg.copyWith(
          color: AppColors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    TextInputType keyboardType = TextInputType.text,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.inputBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.outlineVariant),
      ),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        style: AppTypography.bodyMd.copyWith(color: AppColors.onSurface),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: AppTypography.bodyMd.copyWith(color: AppColors.outline),
          prefixIcon: Icon(icon, color: AppColors.outline, size: 20),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
        ),
      ),
    );
  }
}