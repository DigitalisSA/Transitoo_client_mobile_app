// lib/screens/profile_setup_screen.dart
// WhatsApp-style "Profile Info" screen for first-time users.

import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../core/localization/app_localizations.dart';
import '../core/services/auth_service.dart';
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
  final _usernameController = TextEditingController();
  final _phoneController = TextEditingController(); // NEW

  File? _avatarFile;
  String? _avatarUrl;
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
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _usernameController.dispose();
    _phoneController.dispose(); // NEW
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

  /// Basic phone check: optional field, but if filled must look like a phone.
  bool _isValidPhone(String phone) {
    if (phone.isEmpty) return true; // optional
    // Allow +, digits, spaces, dashes; require at least 8 digits
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 8) return false;
    return RegExp(r'^[\d\s\-\+\(\)]+$').hasMatch(phone);
  }

  Future<void> _handleSave() async {
    final l = AppLocalizations.of(context);
    final firstName = _firstNameController.text.trim();
    final phone = _phoneController.text.trim();

    if (firstName.isEmpty) {
      _showSnackBar(l.t('profile.firstName') + ' *', isError: true);
      return;
    }

    if (!_isValidPhone(phone)) {
      _showSnackBar(
        l.t('profile.invalidPhone'), // add this key, or use a fixed string
        isError: true,
      );
      return;
    }

    setState(() => _isLoading = true);

    final fields = <String, String>{
      'first_name': firstName,
      if (_usernameController.text.trim().isNotEmpty)
        'username': _usernameController.text.trim(),
      if (phone.isNotEmpty) 'phone': phone, // NEW — sent to TCS
    };

    final result = await AuthService.updateProfileWithAvatar(
      fields: fields,
      avatarFile: _avatarFile,
    );

    setState(() => _isLoading = false);

    if (!mounted) return;

    if (result['success'] == true) {
      _showSnackBar(l.t('profile.profileSaved'), isError: false);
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

                // First name
                _buildLabel(l.t('profile.firstName') + ' *'),
                const SizedBox(height: 8),
                _buildTextField(
                  controller: _firstNameController,
                  hint: l.t('profile.firstNameHint'),
                  icon: LucideIcons.user,
                ),
                const SizedBox(height: 20),

                // Phone (NEW)
                _buildLabel(l.t('profile.phoneOptional')),
                const SizedBox(height: 8),
                _buildTextField(
                  controller: _phoneController,
                  hint: l.t('profile.phoneHint'), // e.g. +237 6XX XXX XXX
                  icon: LucideIcons.phone,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(
                      RegExp(r'[\d\s\-\+\(\)]'),
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // Username
                _buildLabel(l.t('profile.usernameOptional')),
                const SizedBox(height: 8),
                _buildTextField(
                  controller: _usernameController,
                  hint: l.t('profile.usernameHint'),
                  icon: LucideIcons.at_sign,
                ),
                const SizedBox(height: 40),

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
    List<TextInputFormatter>? inputFormatters,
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
        inputFormatters: inputFormatters,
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