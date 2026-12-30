// lib/core/widgets/location_autocomplete_field.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:latlong2/latlong.dart';
import '../localization/app_localizations.dart';
import '../theme/app_colors.dart';
import '../utils/location_utils.dart';

class LocationAutocompleteField extends StatefulWidget {
  final String labelKey;
  final String hintKey;
  final IconData icon;
  final Color iconColor;
  final LocationPlace? selectedPlace;
  final ValueChanged<LocationPlace?> onPlaceSelected;
  final Future<void> Function()? onUseCurrentLocation;

  /// NEW: reports focus changes → the booking sheet expands/collapses
  /// its "search mode" (near-fullscreen panel above the keyboard).
  final ValueChanged<bool>? onFocusChanged;

  /// NEW: external focus node — the booking sheet chains
  /// pickup → delivery after a selection.
  final FocusNode? focusNode;

  /// IGNORED — kept so the previous Google-based call sites compile.
  final String? googleApiKey;

  const LocationAutocompleteField({
    super.key,
    required this.labelKey,
    required this.hintKey,
    required this.icon,
    required this.iconColor,
    this.selectedPlace,
    required this.onPlaceSelected,
    this.onUseCurrentLocation,
    this.onFocusChanged,
    this.focusNode,
    this.googleApiKey,
  });

  @override
  State<LocationAutocompleteField> createState() =>
      _LocationAutocompleteFieldState();
}

class _LocationAutocompleteFieldState extends State<LocationAutocompleteField> {
  final TextEditingController _controller = TextEditingController();
  FocusNode? _internalFocusNode; // only if no external node is provided
  Timer? _debounce;

  bool _focused = false;
  bool _isSearching = false;
  List<LocationPlace> _results = const [];
  bool _showUseText = false;
  bool _resolvingCurrentLocation = false;
  String _lastQuery = '';

  FocusNode get _focusNode =>
      widget.focusNode ?? (_internalFocusNode ??= FocusNode());

  bool get _hasSelection => widget.selectedPlace != null;

  /// Panel is visible while focused AND (searching | results | fallback |
  /// empty text → "use current location" row).
  bool get _showSuggestions {
    if (_resolvingCurrentLocation) return true;
    if (!_focused) return false;
    if (_isSearching || _results.isNotEmpty || _showUseText) return true;
    return _controller.text.trim().isEmpty && !_hasSelection;
  }

  @override
  void initState() {
    super.initState();
    _controller.text = widget.selectedPlace?.name ?? '';
    _controller.addListener(_onControllerChanged);
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(covariant LocationAutocompleteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep the text in sync when the selection changes from the parent
    // (flow reset, "use current location", etc.).
    if (widget.selectedPlace?.id != oldWidget.selectedPlace?.id) {
      _controller.text = widget.selectedPlace?.name ?? '';
      _results = const [];
      _showUseText = false;
      _isSearching = false;
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _focusNode.removeListener(_onFocusChanged);
    _internalFocusNode?.dispose(); // dispose only the node we own
    super.dispose();
  }

  String _lang() => Localizations.localeOf(context).languageCode;

  // Keeps the clear (✕) button in sync while typing.
  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  void _onFocusChanged() {
    final focused = _focusNode.hasFocus;
    if (focused == _focused) return;
    _focused = focused;
    if (mounted) setState(() {});
    widget.onFocusChanged?.call(focused);

    if (focused) {
      final text = _controller.text.trim();
      if (text.length >= 3 && !_hasSelection) {
        _search(text);
      }
    } else {
      _debounce?.cancel();
      // Keep the panel content while the GPS / permission flow is running
      // (the system dialog temporarily steals focus from this field).
      if (!_resolvingCurrentLocation) {
        _results = const [];
        _showUseText = false;
        _isSearching = false;
      }
    }
  }

  // ═══════════════════════════════════════════════════════════
  // SEARCH
  // ═══════════════════════════════════════════════════════════
  void _onChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();

    if (q.length < 3) {
      if (mounted) {
        setState(() {
          _isSearching = false;
          _results = const [];
          _showUseText = false;
        });
      }
      return;
    }

    // 600 ms debounce — Nominatim public policy: max 1 req/s.
    _debounce = Timer(const Duration(milliseconds: 600), () => _search(q));
  }

  Future<void> _search(String query) async {
    if (query != _controller.text.trim()) return; // stale request
    _lastQuery = query;
    if (mounted) setState(() => _isSearching = true);

    try {
      final results = await searchPlaces(query, language: _lang());
      if (!mounted || query != _lastQuery) return;
      if (query != _controller.text.trim()) return; // user kept typing
      setState(() {
        _isSearching = false;
        _results = results;
        _showUseText = results.isEmpty;
      });
    } catch (e) {
      print('[LocationField] search error: $e');
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _results = const [];
        _showUseText = true;
      });
    }
  }

  // ═══════════════════════════════════════════════════════════
  // SELECTION
  // ═══════════════════════════════════════════════════════════
  void _selectPlace(LocationPlace place) {
    _debounce?.cancel();
    _results = const [];
    _showUseText = false;
    _isSearching = false;
    _controller.text = place.name;
    // The parent may chain focus to the next field (pickup → delivery)
    // or unfocus — we deliberately do NOT unfocus here.
    widget.onPlaceSelected(place);
    if (mounted) setState(() {});
  }

  Future<void> _useCurrentLocation() async {
    if (_resolvingCurrentLocation) return; // no double GPS flow
    setState(() => _resolvingCurrentLocation = true);
    try {
      await widget.onUseCurrentLocation?.call();
    } finally {
      if (mounted) setState(() => _resolvingCurrentLocation = false);
    }
  }

  Future<void> _useText(String text) async {
    final l = AppLocalizations.of(context);

    // Best-effort: geocode the raw text via Nominatim.
    final place = await geocodeText(text, language: _lang());

    final LocationPlace result =
        place ??
        LocationPlace(
          id: 'manual_${DateTime.now().millisecondsSinceEpoch}',
          name: text,
          address: text,
          latLng: kCameroonCenter,
        );

    if (!mounted) return;
    _results = const [];
    _showUseText = false;
    _controller.text = result.name;
    widget.onPlaceSelected(result);
    setState(() {});

    if (place == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l.t('map.approximateToast', {'address': text})),
          backgroundColor: AppColors.deepNavy,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    }
  }

  // ═══════════════════════════════════════════════════════════
  // INLINE SUGGESTIONS PANEL (replaces the old Overlay dropdown)
  // ═══════════════════════════════════════════════════════════
  Widget _buildSuggestions(AppLocalizations l) {
    if (!_showSuggestions) return const SizedBox.shrink();

    final query = _controller.text.trim();
    final children = <Widget>[];

    if (_resolvingCurrentLocation) {
      // GPS / permission flow in progress — visible feedback, panel alive.
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: AppColors.fleetGreen,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  l.t('booking.detectingLocation'),
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    } else if (_isSearching) {
      children.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: AppColors.fleetGreen,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                l.t('common.loading'),
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      );
    } else if (_results.isNotEmpty) {
      for (final place in _results) {
        children.add(_resultTile(place));
      }
    } else if (_showUseText && query.isNotEmpty) {
      // Search failed / no results → manual "use text" fallback.
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
          child: Text(
            l.t('map.apiLimitHint'),
            style: TextStyle(fontSize: 11, color: AppColors.onSurfaceVariant),
          ),
        ),
      );
      children.add(
        _actionTile(
          icon: LucideIcons.corner_down_left,
          label: l.t('map.useText', {'text': query}),
          onTap: () => _useText(query),
        ),
      );
    } else if (query.isEmpty &&
        !_hasSelection &&
        widget.onUseCurrentLocation != null) {
      // Empty field → "use current location" shortcut.
      children.add(
        _actionTile(
          icon: LucideIcons.locate_fixed,
          label: l.t('booking.currentLocation'),
          onTap: _useCurrentLocation,
        ),
      );
    }

    if (children.isEmpty) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.outlineVariant.withOpacity(0.4)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  Widget _resultTile(LocationPlace place) {
    return InkWell(
      onTap: () => _selectPlace(place),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(LucideIcons.map_pin, size: 16, color: widget.iconColor),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    place.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    place.address,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionTile({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 16, color: AppColors.fleetGreen),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.fleetGreen,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // FIELD
  // ═══════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _controller,
          focusNode: _focusNode,
          onChanged: _onChanged,
          autocorrect: false,
          textInputAction: TextInputAction.search,
          // Keyboard "search": pick the first result if any, else search.
          onSubmitted: (value) {
            if (_results.isNotEmpty) {
              _selectPlace(_results.first);
            } else {
              final q = value.trim();
              if (q.length >= 3) _search(q);
            }
          },
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            labelText: l.t(widget.labelKey),
            hintText: l.t(widget.hintKey),
            prefixIcon: Icon(widget.icon, color: widget.iconColor, size: 20),
            suffixIcon:
                (_controller.text.isNotEmpty || _hasSelection)
                    ? IconButton(
                      icon: const Icon(LucideIcons.x, size: 16),
                      onPressed: () {
                        _controller.clear();
                        _results = const [];
                        _showUseText = false;
                        widget.onPlaceSelected(null);
                        if (mounted) setState(() {});
                      },
                    )
                    : null,
            filled: true,
            fillColor: AppColors.surfaceContainerLowest,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 14,
            ),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: AppColors.outlineVariant.withOpacity(0.4),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(
                color: AppColors.outlineVariant.withOpacity(0.4),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: widget.iconColor, width: 1.5),
            ),
          ),
        ),
        _buildSuggestions(l),
      ],
    );
  }
}
