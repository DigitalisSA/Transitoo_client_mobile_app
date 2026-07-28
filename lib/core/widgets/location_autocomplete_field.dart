// lib/core/widgets/location_autocomplete_field.dart
// Custom Places autocomplete using the NEW Places API (v1).
// Graceful fallback when quota exceeded — allows manual entry.

import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons/lucide_icons.dart';
import 'package:uuid/uuid.dart';
import '../localization/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../utils/location_utils.dart';

class PlaceSuggestion {
  final String placeId;
  final String description;
  final String mainText;
  final String secondaryText;

  PlaceSuggestion({
    required this.placeId,
    required this.description,
    required this.mainText,
    required this.secondaryText,
  });
}

class LocationAutocompleteField extends StatefulWidget {
  final String labelKey;
  final String hintKey;
  final IconData icon;
  final Color iconColor;
  final LocationPlace? selectedPlace;
  final ValueChanged<LocationPlace?> onPlaceSelected;
  final VoidCallback? onUseCurrentLocation;
  final String googleApiKey;

  const LocationAutocompleteField({
    super.key,
    required this.labelKey,
    required this.hintKey,
    required this.icon,
    required this.iconColor,
    this.selectedPlace,
    required this.onPlaceSelected,
    this.onUseCurrentLocation,
    required this.googleApiKey,
  });

  @override
  State<LocationAutocompleteField> createState() =>
      _LocationAutocompleteFieldState();
}

class _LocationAutocompleteFieldState
    extends State<LocationAutocompleteField> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final LayerLink _layerLink = LayerLink();

  String? _sessionToken;
  List<PlaceSuggestion> _suggestions = [];
  bool _isLoading = false;
  bool _quotaExceeded = false;
  bool _ignoreNextTextChange = false;
  Timer? _debounceTimer;
  OverlayEntry? _overlayEntry;
  bool _isSelectingPlace = false;

  @override
  void initState() {
    super.initState();
    if (widget.selectedPlace != null) {
      _controller.text = widget.selectedPlace!.name;
    }
    _sessionToken = const Uuid().v4();
    _focusNode.addListener(_onFocusChanged);
    _controller.addListener(_onTextChanged);
  }

  @override
  void didUpdateWidget(covariant LocationAutocompleteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedPlace != oldWidget.selectedPlace) {
      _ignoreNextTextChange = true;
      _controller.text = widget.selectedPlace?.name ?? '';
      _hideOverlay();
    }
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus) {
      Future.delayed(const Duration(milliseconds: 150), () {
        if (mounted && !_focusNode.hasFocus) {
          _hideOverlay();
        }
      });
    }
  }

  void _onTextChanged() {
    if (_ignoreNextTextChange) {
      _ignoreNextTextChange = false;
      return;
    }

    _debounceTimer?.cancel();
    final text = _controller.text;

    if (text.length < 2) {
      _hideOverlay();
      return;
    }

    if (_quotaExceeded) {
      _showManualEntryOption(text);
      return;
    }

    _debounceTimer = Timer(const Duration(milliseconds: 500), () {
      _fetchSuggestions(text);
    });
  }

  Future<void> _fetchSuggestions(String input) async {
    if (!mounted) return;
    if (_controller.text != input) return;
    if (_isSelectingPlace) return;

    setState(() => _isLoading = true);

    try {
      final uri = Uri.parse('https://places.googleapis.com/v1/places:autocomplete');
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'X-Goog-Api-Key': widget.googleApiKey,
          'X-Android-Package': 'com.example.client_app',
          'X-Android-Cert': 'AE473E021430A5720084AA782EC525933A333316',
        },
        body: jsonEncode({
          'input': input,
          'languageCode': AppLocalizations.of(context).locale.languageCode,
          'sessionToken': _sessionToken,
        }),
      );

      if (!mounted) return;

      if (response.statusCode == 429) {
        print('[autocomplete] Quota exceeded (429). Switching to manual mode.');
        setState(() => _quotaExceeded = true);
        _showManualEntryOption(input);
        return;
      }

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final suggestions = <PlaceSuggestion>[];

        if (data['suggestions'] != null) {
          for (var s in data['suggestions']) {
            if (s['placePrediction'] != null) {
              final pred = s['placePrediction'];
              final text = pred['text']?['text'] ?? '';
              final structured = pred['structuredFormat'];
              final mainText = structured?['mainText']?['text'] ?? text;
              final secondaryText =
                  structured?['secondaryText']?['text'] ?? '';

              suggestions.add(PlaceSuggestion(
                placeId: pred['placeId'] ?? '',
                description: text,
                mainText: mainText,
                secondaryText: secondaryText,
              ));
            }
          }
        }

        setState(() => _suggestions = suggestions);
        if (suggestions.isNotEmpty && !_isSelectingPlace) {  // <-- ADD CHECK
          _showOverlay();
        } else {
          _hideOverlay();
        }
      } else {
        print('Places API error: ${response.statusCode} ${response.body}');
        _showManualEntryOption(input);
      }
    } catch (e) {
      print('Fetch suggestions error: $e');
      _showManualEntryOption(input);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _geocodeAndSelect(String address) async {
    final l = AppLocalizations.of(context);
    if (!mounted) return;
    setState(() => _isLoading = true);

    try {
      final uri = Uri.parse(
        'https://maps.googleapis.com/maps/api/geocode/json',
      ).replace(queryParameters: {
        'address': address,
        'key': widget.googleApiKey,
        'language': l.locale.languageCode,
      });

      final response = await http.get(
        uri,
        headers: {
          'X-Android-Package': 'com.example.client_app',
          'X-Android-Cert': 'AE473E021430A5720084AA782EC525933A333316',
        },
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final results = data['results'] as List<dynamic>?;

        if (results != null && results.isNotEmpty) {
          final first = results.first;
          final location = first['geometry']['location'];
          final lat = location['lat'] as double?;
          final lng = location['lng'] as double?;

          if (lat != null && lng != null) {
            final place = LocationPlace(
              id: 'manual_${address.hashCode}',
              name: address,
              address: first['formatted_address'] ?? address,
              latLng: LatLng(lat, lng),
            );
            widget.onPlaceSelected(place);
            _hideOverlay();
            return;
          }
        }
      }

      _createFallbackPlace(address);
    } catch (e) {
      print('Geocoding fallback error: $e');
      _createFallbackPlace(address);
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
        _isSelectingPlace = false;            
      }
    }
  }

  void _createFallbackPlace(String address) {
    final l = AppLocalizations.of(context);
    final place = LocationPlace(
      id: 'manual_${address.hashCode}',
      name: address,
      address: address,
      latLng: const LatLng(3.8480, 11.5021),
    );
    widget.onPlaceSelected(place);
    _hideOverlay();
    _isSelectingPlace = false;

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l.t('map.approximateToast', {'address': address})),
          backgroundColor: AppColors.navOrange,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  void _showManualEntryOption(String text) {
    _hideOverlay();
    final l = AppLocalizations.of(context);
    final overlay = Overlay.of(context);
    final renderBox = context.findRenderObject() as RenderBox;
    final size = renderBox.size;

    _overlayEntry = OverlayEntry(
      builder: (context) => Positioned(
        width: size.width,
        child: CompositedTransformFollower(
          link: _layerLink,
          showWhenUnlinked: false,
          offset: Offset(0, size.height + 4),
          child: Material(
            elevation: 0,
            color: Colors.transparent,
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppColors.outlineVariant.withOpacity(0.2),
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.deepNavy.withOpacity(0.12),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_quotaExceeded)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.navOrange.withOpacity(0.08),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(16),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            LucideIcons.alertTriangle,
                            size: 16,
                            color: AppColors.navOrange,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l.t('map.searchLimit'),
                              style: AppTypography.bodySm.copyWith(
                                color: AppColors.navOrange,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  InkWell(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      _geocodeAndSelect(text);
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppColors.fleetGreen.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              LucideIcons.mapPin,
                              size: 16,
                              color: AppColors.fleetGreen,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  l.t('map.useText', {'text': text}),
                                  style: AppTypography.bodyMd.copyWith(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  _quotaExceeded
                                      ? l.t('map.manualEntry')
                                      : l.t('common.search'),
                                  style: AppTypography.bodySm.copyWith(
                                    color: AppColors.onSurfaceVariant,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_isLoading)
                            const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.fleetGreen,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    overlay.insert(_overlayEntry!);
  }

  void _showOverlay() {
    _hideOverlay();
    final overlay = Overlay.of(context);
    final renderBox = context.findRenderObject() as RenderBox;
    final size = renderBox.size;

    _overlayEntry = OverlayEntry(
      builder: (context) => Positioned(
        width: size.width,
        child: CompositedTransformFollower(
          link: _layerLink,
          showWhenUnlinked: false,
          offset: Offset(0, size.height + 4),
          child: Material(
            elevation: 0,
            color: Colors.transparent,
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppColors.outlineVariant.withOpacity(0.2),
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.deepNavy.withOpacity(0.12),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 8),
                shrinkWrap: true,
                itemCount: _suggestions.length,
                itemBuilder: (context, index) {
                  final option = _suggestions[index];
                  return InkWell(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      _isSelectingPlace = true;   
                      _ignoreNextTextChange = true;
                      _controller.text = option.description;
                      _suggestions.clear();
                      _hideOverlay();
                      _focusNode.unfocus();
                      _fetchPlaceDetails(option.placeId);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            LucideIcons.mapPin,
                            size: 16,
                            color: AppColors.fleetGreen,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  option.mainText,
                                  style: AppTypography.bodyMd.copyWith(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (option.secondaryText.isNotEmpty)
                                  Text(
                                    option.secondaryText,
                                    style: AppTypography.bodySm.copyWith(
                                      color: AppColors.onSurfaceVariant,
                                      fontSize: 12,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );

    overlay.insert(_overlayEntry!);
  }

  Future<void> _fetchPlaceDetails(String placeId) async {
    final l = AppLocalizations.of(context);
    try {
      final uri = Uri.parse(
        'https://places.googleapis.com/v1/places/$placeId',
      ).replace(queryParameters: {
        'fields': 'id,displayName,formattedAddress,location',
      });

      final response = await http.get(
        uri,
        headers: {
          'X-Goog-Api-Key': widget.googleApiKey,
          'X-Goog-FieldMask': 'id,displayName,formattedAddress,location',
          'X-Android-Package': 'com.example.client_app',
          'X-Android-Cert': 'AE473E021430A5720084AA782EC525933A333316',
        },
      );

      if (response.statusCode == 429) {
        setState(() => _quotaExceeded = true);
        _geocodeAndSelect(_controller.text);
        return;
      }

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final place = LocationPlace(
          id: data['id'] ?? placeId,
          name: data['displayName']?['text'] ??
              data['formattedAddress'] ??
              '',
          address: data['formattedAddress'] ?? '',
          latLng: LatLng(
            data['location']?['latitude'] ?? 0.0,
            data['location']?['longitude'] ?? 0.0,
          ),
        );
        widget.onPlaceSelected(place);
      } else {
        print('Place details error: ${response.statusCode} ${response.body}');
        _geocodeAndSelect(_controller.text);
      }
    } catch (e) {
      print('Place details error: $e');
      _geocodeAndSelect(_controller.text);
    } finally {
      if (mounted) {
        setState(() => _isSelectingPlace = false);   // <-- UNLOCK
      }
    }
  }

  void _hideOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  void _clearSelection() {
    _controller.clear();
    _sessionToken = const Uuid().v4();
    _quotaExceeded = false;
    _hideOverlay();
    widget.onPlaceSelected(null);
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _hideOverlay();
    _controller.removeListener(_onTextChanged);
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.labelKey.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text(
              l.t(widget.labelKey),
              style: AppTypography.labelLg.copyWith(
                fontSize: 12,
                color: AppColors.onSurfaceVariant,
              ),
            ),
          ),
        CompositedTransformTarget(
          link: _layerLink,
          child: Container(
            decoration: BoxDecoration(
              color: AppColors.inputBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: widget.selectedPlace != null
                    ? AppColors.deepNavy
                    : _quotaExceeded
                        ? AppColors.navOrange
                        : AppColors.outlineVariant.withOpacity(0.4),
                width: widget.selectedPlace != null ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 16),
                Icon(
                  widget.icon,
                  color: _quotaExceeded ? AppColors.navOrange : widget.iconColor,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    focusNode: _focusNode,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) {
                      _debounceTimer?.cancel();
                      _hideOverlay();
                      _focusNode.unfocus();
                    },
                    decoration: InputDecoration(
                      hintText: _quotaExceeded
                          ? l.t('map.apiLimitHint')
                          : l.t(widget.hintKey),
                      hintStyle: AppTypography.bodyMd.copyWith(
                        color: _quotaExceeded
                            ? AppColors.navOrange
                            : AppColors.outline,
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: 16,
                      ),
                      isDense: true,
                      suffixIcon: _isLoading
                          ? Container(
                              width: 20,
                              height: 20,
                              padding: const EdgeInsets.all(12),
                              child: const CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.fleetGreen,
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
                if (widget.onUseCurrentLocation != null)
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      widget.onUseCurrentLocation!();
                    },
                    child: Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.fleetGreen.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        LucideIcons.crosshair,
                        size: 16,
                        color: AppColors.fleetGreen,
                      ),
                    ),
                  ),
                if (widget.selectedPlace != null)
                  GestureDetector(
                    onTap: _clearSelection,
                    child: Container(
                      margin: const EdgeInsets.only(right: 12),
                      child: Icon(
                        LucideIcons.x,
                        size: 16,
                        color: AppColors.outline,
                      ),
                    ),
                  ),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ],
    );
  }
}