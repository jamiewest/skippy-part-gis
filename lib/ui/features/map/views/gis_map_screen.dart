import 'package:riverside_atlas/ui/features/map/widgets/active_layers_card.dart';
import 'package:riverside_atlas/ui/features/map/widgets/overlay_feature_inspector.dart';
import 'package:riverside_atlas/ui/features/map/widgets/spot_xray_panel.dart';
import 'package:riverside_atlas/ui/features/map/widgets/view_discovery_panel.dart';
import 'package:riverside_atlas/ui/features/map/widgets/route_builder_panel.dart';
import 'package:riverside_atlas/ui/features/map/widgets/route_map_layer.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_marker_cluster/flutter_map_marker_cluster.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/app/atlas_info.dart';
import 'package:riverside_atlas/app/theme.dart';
import 'package:riverside_atlas/data/services/app_preferences.dart';
import 'package:riverside_atlas/data/services/web_research.dart';
import 'package:riverside_atlas/ui/features/settings/about_page.dart';
import 'package:riverside_atlas/ui/features/settings/settings_page.dart';
import 'package:riverside_atlas/data/services/arcgis_image_tile_provider.dart';
import 'package:riverside_atlas/data/services/place_search_service.dart';
import 'package:riverside_atlas/domain/models/address.dart';
import 'package:riverside_atlas/domain/models/alpr_camera.dart';
import 'package:riverside_atlas/domain/models/area_selection.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/imagery_layer.dart';
import 'package:riverside_atlas/domain/models/map_place_suggestion.dart';
import 'package:riverside_atlas/domain/models/overlay_symbology.dart';
import 'package:riverside_atlas/domain/models/parcel.dart';
import 'package:riverside_atlas/domain/models/region_boundary.dart';
import 'package:riverside_atlas/domain/models/spot_xray.dart';
import 'package:riverside_atlas/domain/models/viewport_hierarchy.dart';
import 'package:riverside_atlas/ui/features/map/property_clipboard_text.dart';
import 'package:riverside_atlas/ui/features/map/view_models/active_overlay.dart';
import 'package:riverside_atlas/ui/features/map/view_models/gis_map_view_model.dart';
import 'package:riverside_atlas/ui/features/map/widgets/area_results_panel.dart';
import 'package:riverside_atlas/ui/features/map/widgets/area_edit_layer.dart';
import 'package:riverside_atlas/ui/features/map/view_models/map_assistant.dart';
import 'package:riverside_atlas/ui/features/map/widgets/area_select_overlay.dart';
import 'package:riverside_atlas/ui/features/map/widgets/assistant_panel.dart';
import 'package:riverside_atlas/ui/features/map/widgets/county_menu_button.dart';
import 'package:riverside_atlas/ui/features/map/widgets/geography_breadcrumb_bar.dart';
import 'package:riverside_atlas/ui/features/map/widgets/layer_catalog_sheet.dart';

import 'package:riverside_atlas/ui/features/map/widgets/workspace_layout.dart';
import 'package:riverside_atlas/ui/features/map/widgets/assistant_composer.dart';
import 'package:riverside_atlas/ui/features/map/widgets/compact_sheet.dart';
import 'package:riverside_atlas/data/services/content_sharing.dart';

part 'compact_workspace.dart';

/// The width at and above which the workspace shows the full desktop layout:
/// the control pane, the map, and room for the search panel beside both.
const _desktopBreakpoint = 940.0;

/// The height the desktop layout also needs.
///
/// Width alone is not enough: a phone held sideways is wider than this
/// breakpoint and barely 400pt tall, and the desktop pane's stacked header,
/// search field and scrolling body have nowhere to go on it.
const _desktopMinHeight = 600.0;

/// The width at and above which the control pane sits beside the map.
///
/// This is the narrowest real tablet in portrait (iPad mini, 744pt). Below it
/// a pane wide enough to read leaves the map narrower than the pane, so the
/// compact layout — a full-bleed map with its chrome floating over it — is
/// the better answer.
const _tabletBreakpoint = 744.0;

const _defaultCenter = LatLng(33.9806, -117.3755);

/// The adaptive search-and-map workspace.
class GisMapScreen extends StatefulWidget {
  /// Creates a map workspace using [viewModel].
  const GisMapScreen({
    required this.viewModel,
    this.preferences,
    this.countySelection,
    this.initialCenter = _defaultCenter,
    this.initialBounds,
    this.cameraFitGeneration = 0,
    this.enableBaseMap = true,
    this.onOpenWebSearch,
    this.assistant,
    this.assistantFactory,
    super.key,
  });

  /// State and commands for the map experience.
  final GisMapViewModel viewModel;

  /// Persisted UI preferences, or null to manage an internal instance.
  final AppPreferencesController? preferences;

  /// Counties the workspace can switch between.
  ///
  /// The county menu is hidden when this is null, which is how a workspace
  /// built for a single county behaves.
  final CountySelection? countySelection;

  /// Where the map opens, normally the active county's centre.
  ///
  /// Ignored when [initialBounds] is supplied.
  final LatLng initialCenter;

  /// The rectangle the map frames on open, normally the active county.
  ///
  /// County sizes differ by two orders of magnitude, so opening every one at
  /// the same zoom would put San Francisco under a city block and Inyo under a
  /// mountain range. Framing the extent shows the whole county either way.
  final GeoBounds? initialBounds;

  /// Incrementing this refits the camera to [initialBounds] on county switch.
  final int cameraFitGeneration;

  /// Whether remote raster tiles should be rendered.
  final bool enableBaseMap;

  /// Overrides external web research launching, primarily for tests.
  final WebResearchLauncher? onOpenWebSearch;

  /// The map assistant, or null to leave the workspace without one.
  ///
  /// Opening the panel reserves space beside or below the workspace so map
  /// controls and drawing gestures remain accessible.
  final MapAssistant? assistant;

  /// Resolves the production assistant and its saved credentials on opening chat.
  final MapAssistant Function()? assistantFactory;

  @override
  State<GisMapScreen> createState() => _GisMapScreenState();
}

class _GisMapScreenState extends State<GisMapScreen> {
  final MapController _mapController = MapController();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  bool _assistantOpen = false;
  bool get _hasAssistant =>
      widget.assistant != null || widget.assistantFactory != null;
  MapAssistant? _resolvedAssistant;
  MapAssistant get _chatAssistant =>
      widget.assistant ?? (_resolvedAssistant ??= widget.assistantFactory!());
  final AssistantComposer _composer = AssistantComposer();
  final GlobalKey<_CompactWorkspaceState> _compactKey =
      GlobalKey<_CompactWorkspaceState>();
  ViewportHierarchy? _hierarchy;
  GeoBounds? _lastCameraBounds;
  double? _lastCameraZoom;
  LatLng? _lastCameraCenter;
  Timer? _autoSwitchTimer;
  late final AppPreferencesController _preferences =
      widget.preferences ?? AppPreferencesController();
  bool get _ownsPreferences => widget.preferences == null;
  bool _settingsOpen = false;

  void _onViewModelChanged() {
    final bounds = _lastCameraBounds;
    final zoom = _lastCameraZoom;
    final center = _lastCameraCenter;
    if (bounds == null || zoom == null || center == null) return;
    _recomputeHierarchy(bounds, zoom, center, scheduleAutoSwitch: false);
  }

  /// Tracks the viewport's `Country › State › County › City` hierarchy and
  /// auto-switches county in-place when zoom isolates a single jurisdiction.
  void _handleViewportChanged(GeoBounds bounds, double zoom, LatLng center) {
    _lastCameraBounds = bounds;
    _lastCameraZoom = zoom;
    _lastCameraCenter = center;
    _recomputeHierarchy(bounds, zoom, center, scheduleAutoSwitch: true);
  }

  void _recomputeHierarchy(
    GeoBounds bounds,
    double zoom,
    LatLng center, {
    required bool scheduleAutoSwitch,
  }) {
    final next = resolveViewportHierarchy(
      bounds: bounds,
      zoom: zoom,
      center: center,
      countySelection: widget.countySelection,
      activeBoundary: widget.viewModel.boundary,
      activeCountyExtent: widget.viewModel.countyExtent,
      visibleCities: widget.viewModel.visibleCities,
      focusedCityName: widget.viewModel.focusedCityName,
    );
    final autoTargetChanged =
        next.autoSwitchCounty?.id != _hierarchy?.autoSwitchCounty?.id;
    if (scheduleAutoSwitch || autoTargetChanged) {
      _autoSwitchTimer?.cancel();
      final target = next.autoSwitchCounty;
      final onAutoSelect = widget.countySelection?.onAutoSelect;
      if (target != null &&
          onAutoSelect != null &&
          widget.viewModel.mode == DataMode.live &&
          !widget.viewModel.snapshotStatus.isImporting &&
          widget.viewModel.areaSelection == null) {
        _autoSwitchTimer = Timer(const Duration(milliseconds: 350), () {
          if (!mounted) return;
          if (widget.viewModel.mode != DataMode.live ||
              widget.viewModel.snapshotStatus.isImporting ||
              widget.viewModel.areaSelection != null) {
            return;
          }
          if (_hierarchy?.autoSwitchCounty?.id == target.id &&
              widget.countySelection?.activeId != target.id) {
            onAutoSelect(target);
          }
        });
      }
    }
    if (next == _hierarchy) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() => _hierarchy = next);
      }
    });
  }

  void _selectHierarchyCrumb(HierarchyCrumb crumb) {
    if (crumb.level == MapZoomScope.city && crumb.city != null) {
      widget.viewModel.setFocusedCity(crumb.city!.name);
    } else if (crumb.level.index <= MapZoomScope.county.index) {
      widget.viewModel.setFocusedCity(null);
    }
    _fitMapBounds(_mapController, crumb.bounds);
  }

  void _selectCityFocus(CityFocusOption city) {
    widget.viewModel.setFocusedCity(city.name);
    _fitMapBounds(_mapController, city.bounds);
  }

  @override
  void initState() {
    super.initState();
    if (_ownsPreferences) unawaited(_preferences.load());
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
      atlasAppMenuChannel.setMethodCallHandler(_handleAppMenuCall);
    }
    widget.viewModel.addListener(_onViewModelChanged);
    widget.viewModel.initialize();
  }

  @override
  void didUpdateWidget(GisMapScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewModel, widget.viewModel)) {
      oldWidget.viewModel.removeListener(_onViewModelChanged);
      widget.viewModel.addListener(_onViewModelChanged);
      _autoSwitchTimer?.cancel();
      widget.viewModel.initialize();
      if (widget.cameraFitGeneration != oldWidget.cameraFitGeneration) {
        _hierarchy = null;
        final bounds = widget.initialBounds;
        if (bounds != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _fitMapBounds(_mapController, bounds);
          });
        }
      } else {
        if (oldWidget.viewModel.parcelsVisible &&
            widget.viewModel.parcelsAvailable) {
          widget.viewModel.setParcelsVisible(true);
        }
        if (oldWidget.viewModel.addressesVisible) {
          widget.viewModel.setAddressesVisible(true);
        }
        if (oldWidget.viewModel.alprCamerasVisible) {
          widget.viewModel.setAlprCamerasVisible(true);
        }
        final bounds = _lastCameraBounds;
        final zoom = _lastCameraZoom;
        final center = _lastCameraCenter;
        if (widget.countySelection != null &&
            bounds != null &&
            zoom != null &&
            center != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || widget.viewModel.disposed) return;
            widget.viewModel.updateViewport(bounds, zoom);
            _recomputeHierarchy(
              bounds,
              zoom,
              center,
              scheduleAutoSwitch: false,
            );
          });
        }
      }
    }
  }

  @override
  void dispose() {
    _autoSwitchTimer?.cancel();
    widget.viewModel.removeListener(_onViewModelChanged);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS) {
      atlasAppMenuChannel.setMethodCallHandler(null);
    }
    if (_ownsPreferences) _preferences.dispose();
    _composer.dispose();
    _mapController.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<dynamic> _handleAppMenuCall(MethodCall call) async {
    if (call.method == 'openSettings') {
      unawaited(_openSettings());
    }
  }

  Future<void> _openSettings() async {
    if (_settingsOpen || !mounted) return;
    _settingsOpen = true;
    try {
      await showAtlasSettingsPage(
        context,
        preferences: _preferences,
        viewModel: widget.viewModel,
        onOpenAssistantSettings: _hasAssistant
            ? _openAssistantFromSettings
            : null,
      );
    } finally {
      _settingsOpen = false;
    }
  }

  void _openAssistantFromSettings() {
    if (!mounted || !_hasAssistant) return;
    if (WorkspaceLayout.compactOf(context)) {
      _compactKey.currentState?._openAssistant();
    } else {
      setState(() => _assistantOpen = true);
    }
  }

  String _assistantContextLabel() =>
      widget.viewModel.selectedAddress?.fullAddress ??
      widget.viewModel.selectedParcel?.situsAddress ??
      (widget.viewModel.areaSelection != null
          ? '${widget.viewModel.countyName} · Drawn area'
          : '${widget.viewModel.countyName} · Map view');

  Future<void> _openAbout() {
    return showAtlasAboutPage(context);
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasAssistant) {
      return _workspace();
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (WorkspaceLayout.isCompact(constraints.biggest)) {
          return _workspace(phone: true);
        }
        final panelWidth = math.min(400.0, constraints.maxWidth * 0.4);
        return Stack(
          children: [
            Positioned.fill(
              right: _assistantOpen ? panelWidth : 0,
              child: _workspace(),
            ),
            if (_assistantOpen)
              Positioned(
                top: 0,
                right: 0,
                bottom: 0,
                width: panelWidth,
                child: SafeArea(
                  child: AssistantPanel(
                    assistant: _chatAssistant,
                    composer: _composer,
                    onClose: () => setState(() => _assistantOpen = false),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _openPhoneAssistantHistory() async {
    if (!_hasAssistant) return;
    final assistant = _chatAssistant;
    FocusManager.instance.primaryFocus?.unfocus();
    await Navigator.of(context).push<void>(
      WorkspaceLayout.route(
        context,
        builder: (context) => Scaffold(
          body: SafeArea(
            child: ListenableBuilder(
              listenable: widget.viewModel,
              builder: (context, _) => AssistantPanel(
                assistant: assistant,
                compact: true,
                headerTitle: 'Conversation history',
                contextLabel: _assistantContextLabel(),
                onClose: () => Navigator.of(context).pop(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  VoidCallback? get _openDesktopAssistant => !_hasAssistant || _assistantOpen
      ? null
      : () => setState(() => _assistantOpen = true);

  Widget _workspace({bool phone = false}) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () {
          _searchFocus.requestFocus();
          _searchController.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _searchController.text.length,
          );
        },
        const SingleActivator(LogicalKeyboardKey.escape): _handleEscape,
      },
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(
          listenable: widget.viewModel,
          builder: (context, _) {
            return LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= _desktopBreakpoint &&
                    constraints.maxHeight >= _desktopMinHeight) {
                  return _DesktopWorkspace(
                    onAssistant: _openDesktopAssistant,
                    onOpenSettings: _openSettings,
                    viewModel: widget.viewModel,
                    countySelection: widget.countySelection,
                    initialCenter: widget.initialCenter,
                    initialBounds: widget.initialBounds,
                    hierarchy: _hierarchy,
                    onViewportChanged: _handleViewportChanged,
                    onSelectCrumb: _selectHierarchyCrumb,
                    onSelectCity: _selectCityFocus,
                    mapController: _mapController,
                    searchController: _searchController,
                    searchFocus: _searchFocus,
                    onAddressSelected: _selectAddress,
                    onPlaceSelected: _selectPlace,
                    enableBaseMap: widget.enableBaseMap,
                    onWebSearch: _openWebSearch,
                  );
                }
                if (constraints.maxWidth >= _tabletBreakpoint &&
                    constraints.maxHeight >= _desktopMinHeight) {
                  return _TabletWorkspace(
                    onAssistant: _openDesktopAssistant,
                    onOpenSettings: _openSettings,
                    viewModel: widget.viewModel,
                    countySelection: widget.countySelection,
                    initialCenter: widget.initialCenter,
                    initialBounds: widget.initialBounds,
                    hierarchy: _hierarchy,
                    onViewportChanged: _handleViewportChanged,
                    onSelectCrumb: _selectHierarchyCrumb,
                    onSelectCity: _selectCityFocus,
                    mapController: _mapController,
                    searchController: _searchController,
                    searchFocus: _searchFocus,
                    onAddressSelected: _selectAddress,
                    onPlaceSelected: _selectPlace,
                    enableBaseMap: widget.enableBaseMap,
                    onWebSearch: _openWebSearch,
                  );
                }
                // A narrow workspace on a large screen is one sharing the
                // screen with docked chat, which is already open.
                return _CompactWorkspace(
                  key: _compactKey,
                  resolveAssistant: !_hasAssistant || !phone
                      ? null
                      : () => _chatAssistant,
                  composer: _composer,
                  onOpenAssistantHistory: !_hasAssistant || !phone
                      ? null
                      : _openPhoneAssistantHistory,
                  onOpenSettings: _openSettings,
                  onOpenAbout: _openAbout,
                  viewModel: widget.viewModel,
                  countySelection: widget.countySelection,
                  initialCenter: widget.initialCenter,
                  initialBounds: widget.initialBounds,
                  hierarchy: _hierarchy,
                  onViewportChanged: _handleViewportChanged,
                  onSelectCrumb: _selectHierarchyCrumb,
                  onSelectCity: _selectCityFocus,
                  mapController: _mapController,
                  searchController: _searchController,
                  searchFocus: _searchFocus,
                  onAddressSelected: _selectAddress,
                  onPlaceSelected: _selectPlace,
                  enableBaseMap: widget.enableBaseMap,
                  onWebSearch: _openWebSearch,
                );
              },
            );
          },
        ),
      ),
    );
  }

  void _selectAddress(Address address) {
    widget.viewModel.selectAddress(address);
    _searchController.text = address.fullAddress;
    _searchController.selection = TextSelection.collapsed(
      offset: _searchController.text.length,
    );
    _mapController.move(address.position, 18);
    _searchFocus.unfocus();
  }

  void _selectPlace(MapPlaceSuggestion place) {
    widget.viewModel.clearSearch();
    _searchController.clear();
    _searchFocus.unfocus();
    if (place.kind == MapPlaceKind.county &&
        place.countyId != null &&
        widget.countySelection != null &&
        !widget.viewModel.snapshotStatus.isImporting &&
        place.countyId != widget.countySelection!.activeId) {
      final option = widget.countySelection!.options
          .where((o) => o.id == place.countyId)
          .firstOrNull;
      if (option != null) {
        widget.countySelection!.onSelected(option);
        return;
      }
    }
    if (place.bounds case final bounds?) {
      _fitMapBounds(_mapController, bounds);
    } else {
      _mapController.move(place.center, place.zoom);
    }
  }

  Future<void> _openWebSearch(Uri uri) async {
    final launcher = widget.onOpenWebSearch ?? launchWebResearch;
    var opened = false;
    try {
      opened = await launcher(uri);
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open search in browser.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _handleEscape() {
    final routing = widget.viewModel.routing;
    if (routing != null && (routing.panelOpen || routing.pickingStop != null)) {
      routing.showPanel(false);
      return;
    }
    if (widget.viewModel.areaSelectMode) {
      widget.viewModel.setAreaSelectMode(false);
      return;
    }
    if (widget.viewModel.spotXrayMode) {
      widget.viewModel.setSpotXrayMode(false);
      return;
    }
    if (_searchFocus.hasFocus) {
      _searchController.clear();
      widget.viewModel.clearSearch();
      _searchFocus.unfocus();
      return;
    }
    widget.viewModel.clearIdentifiedOverlay();
    widget.viewModel.clearSpotXray();
    widget.viewModel.clearSelection();
  }
}

class _DesktopWorkspace extends StatelessWidget {
  const _DesktopWorkspace({
    required this.viewModel,
    required this.onAssistant,
    required this.onOpenSettings,
    required this.countySelection,
    required this.initialCenter,
    required this.initialBounds,
    required this.hierarchy,
    required this.onViewportChanged,
    required this.onSelectCrumb,
    required this.onSelectCity,
    required this.mapController,
    required this.searchController,
    required this.searchFocus,
    required this.onAddressSelected,
    required this.onPlaceSelected,
    required this.enableBaseMap,
    required this.onWebSearch,
  });

  final VoidCallback? onAssistant;
  final VoidCallback onOpenSettings;
  final GisMapViewModel viewModel;
  final CountySelection? countySelection;
  final LatLng initialCenter;
  final GeoBounds? initialBounds;
  final ViewportHierarchy? hierarchy;
  final void Function(GeoBounds bounds, double zoom, LatLng center)
  onViewportChanged;
  final ValueChanged<HierarchyCrumb> onSelectCrumb;
  final ValueChanged<CityFocusOption> onSelectCity;
  final MapController mapController;
  final TextEditingController searchController;
  final FocusNode searchFocus;
  final ValueChanged<Address> onAddressSelected;
  final ValueChanged<MapPlaceSuggestion> onPlaceSelected;
  final bool enableBaseMap;
  final ValueChanged<Uri> onWebSearch;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final paneWidth = (constraints.maxWidth * 0.28).clamp(380.0, 440.0);
        return Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                SizedBox(
                  width: paneWidth,
                  child: _ControlPane(
                    onAssistant: onAssistant,
                    onOpenSettings: onOpenSettings,
                    onWebSearch: onWebSearch,
                    countyCenter: initialCenter,
                    mapController: mapController,
                    viewModel: viewModel,
                    countySelection: countySelection,
                    searchController: searchController,
                    searchFocus: searchFocus,
                    onAddressSelected: onAddressSelected,
                    onPlaceSelected: onPlaceSelected,
                  ),
                ),
                VerticalDivider(
                  width: 1,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                Expanded(
                  child: _MapSurface(
                    viewModel: viewModel,
                    mapController: mapController,
                    initialCenter: initialCenter,
                    initialBounds: initialBounds,
                    countySelection: countySelection,
                    hierarchy: hierarchy,
                    onViewportChanged: onViewportChanged,
                    onSelectCrumb: onSelectCrumb,
                    onSelectCity: onSelectCity,
                    enableBaseMap: enableBaseMap,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The layout for tablets and for phones held sideways.
///
/// Wide enough for the control pane beside the map, and keeps the map
/// full-width without squeezing it for a third column.
class _TabletWorkspace extends StatelessWidget {
  const _TabletWorkspace({
    required this.viewModel,
    required this.onAssistant,
    required this.onOpenSettings,
    required this.countySelection,
    required this.initialCenter,
    required this.initialBounds,
    required this.hierarchy,
    required this.onViewportChanged,
    required this.onSelectCrumb,
    required this.onSelectCity,
    required this.mapController,
    required this.searchController,
    required this.searchFocus,
    required this.onAddressSelected,
    required this.onPlaceSelected,
    required this.enableBaseMap,
    required this.onWebSearch,
  });

  final VoidCallback? onAssistant;
  final VoidCallback onOpenSettings;
  final GisMapViewModel viewModel;
  final CountySelection? countySelection;
  final LatLng initialCenter;
  final GeoBounds? initialBounds;
  final ViewportHierarchy? hierarchy;
  final void Function(GeoBounds bounds, double zoom, LatLng center)
  onViewportChanged;
  final ValueChanged<HierarchyCrumb> onSelectCrumb;
  final ValueChanged<CityFocusOption> onSelectCity;
  final MapController mapController;
  final TextEditingController searchController;
  final FocusNode searchFocus;
  final ValueChanged<Address> onAddressSelected;
  final ValueChanged<MapPlaceSuggestion> onPlaceSelected;
  final bool enableBaseMap;
  final ValueChanged<Uri> onWebSearch;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Narrower than the desktop pane, but not so narrow that the layer
        // rows wrap to four lines each; the map keeps the majority of the
        // width at every tablet size either way.
        final paneWidth = (constraints.maxWidth * 0.44).clamp(320.0, 380.0);
        return Scaffold(
          body: SafeArea(
            child: Row(
              children: [
                SizedBox(
                  width: paneWidth,
                  child: _ControlPane(
                    onAssistant: onAssistant,
                    onOpenSettings: onOpenSettings,
                    onWebSearch: onWebSearch,
                    countyCenter: initialCenter,
                    mapController: mapController,
                    viewModel: viewModel,
                    countySelection: countySelection,
                    searchController: searchController,
                    searchFocus: searchFocus,
                    onAddressSelected: onAddressSelected,
                    onPlaceSelected: onPlaceSelected,
                    // A phone on its side is this wide and half as tall;
                    // the pane's header gives up its padding so the list
                    // underneath keeps its rows.
                    dense: constraints.maxHeight < _desktopMinHeight,
                  ),
                ),
                VerticalDivider(
                  width: 1,
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                Expanded(
                  child: _MapSurface(
                    viewModel: viewModel,
                    mapController: mapController,
                    initialCenter: initialCenter,
                    initialBounds: initialBounds,
                    countySelection: countySelection,
                    hierarchy: hierarchy,
                    onViewportChanged: onViewportChanged,
                    onSelectCrumb: onSelectCrumb,
                    onSelectCity: onSelectCity,
                    enableBaseMap: enableBaseMap,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

enum _WorkspaceSection {
  explore('Explore'),
  layers('Layers'),
  offline('Downloads');

  const _WorkspaceSection(this.label);
  final String label;
}

class _ControlPane extends StatefulWidget {
  const _ControlPane({
    required this.countyCenter,
    required this.viewModel,
    required this.onAssistant,
    required this.onOpenSettings,
    required this.mapController,
    required this.countySelection,
    required this.searchController,
    required this.searchFocus,
    required this.onAddressSelected,
    required this.onPlaceSelected,
    required this.onWebSearch,
    this.dense = false,
  });

  final ValueChanged<Uri> onWebSearch;
  final VoidCallback? onAssistant;
  final VoidCallback onOpenSettings;
  final GisMapViewModel viewModel;
  final LatLng countyCenter;
  final MapController mapController;
  final CountySelection? countySelection;
  final TextEditingController searchController;
  final FocusNode searchFocus;
  final ValueChanged<Address> onAddressSelected;
  final ValueChanged<MapPlaceSuggestion> onPlaceSelected;

  /// Whether the pane is short enough that its header has to earn its height.
  ///
  /// A phone held sideways is barely 400pt tall: the wordmark is the first
  /// thing to go, because the county menu and the search field under it are
  /// what the pane is for.
  final bool dense;

  @override
  State<_ControlPane> createState() => _ControlPaneState();
}

class _ControlPaneState extends State<_ControlPane> {
  late _WorkspaceSection _section = _hasDiscovery
      ? _WorkspaceSection.explore
      : _WorkspaceSection.layers;
  bool get _hasDiscovery =>
      widget.viewModel.scanSources != null ||
      widget.viewModel.loadEducation != null;
  bool _catalogOpen = false;
  CatalogScope? _catalogScope;
  bool _editingSearch = false;
  Object? _selectionAtSearch;
  AreaShape? _areaAtSearch;
  Object? get _inspectedFeature =>
      widget.viewModel.identifiedOverlay ??
      widget.viewModel.spotXrayReport ??
      widget.viewModel.selectedAddress ??
      widget.viewModel.selectedParcel;
  AreaShape? _hiddenArea;

  void _setCatalogOpen(bool open, [CatalogScope? scope]) => setState(() {
    _catalogOpen = open;
    _catalogScope = open ? scope : null;
  });

  void _navigate(_WorkspaceSection section) {
    final model = widget.viewModel;
    widget.searchFocus.unfocus();
    widget.searchController.clear();
    model.clearSearch();
    model.clearSelection();
    model.clearIdentifiedOverlay();
    model.clearSpotXray();
    setState(() {
      _section = section;
      _catalogOpen = false;
      _catalogScope = null;
      _editingSearch = false;
      _hiddenArea = model.areaSelection?.shape;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final viewModel = widget.viewModel;
    final dense = widget.dense;
    final inspecting =
        viewModel.selectedAddress != null ||
        viewModel.selectedParcel != null ||
        viewModel.identifiedOverlay != null ||
        viewModel.spotXrayReport != null;
    return Material(
      color: scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: dense
                ? const EdgeInsets.fromLTRB(20, 10, 20, 8)
                : const EdgeInsets.fromLTRB(18, 16, 18, 12),
            child: _BrandHeader(
              mode: viewModel.mode,
              countyName: viewModel.countyName,
              countySelection: widget.countySelection,
              canSwitchCounty: !viewModel.snapshotStatus.isImporting,
              onOpenSettings: widget.onOpenSettings,
              dense: dense,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _SearchField(
              controller: widget.searchController,
              focusNode: widget.searchFocus,
              viewModel: viewModel,
              onSubmitted: (query) {
                _submitTopSearchResult(
                  query: query,
                  places: viewModel.placeResults,
                  addresses: viewModel.searchResults,
                  onAddressSelected: (address) {
                    setState(() => _editingSearch = false);
                    widget.onAddressSelected(address);
                  },
                  onPlaceSelected: (place) {
                    setState(() => _editingSearch = false);
                    widget.onPlaceSelected(place);
                  },
                );
              },
              onEdited: () => setState(() {
                _editingSearch = true;
                _selectionAtSearch = _inspectedFeature;
                _areaAtSearch = viewModel.areaSelection?.shape;
                _catalogOpen = false;
              }),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              dense ? 4 : 12,
              16,
              dense ? 4 : 12,
            ),
            child: SegmentedButton<_WorkspaceSection>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              segments: [
                for (final section in _WorkspaceSection.values)
                  ButtonSegment(value: section, label: Text(section.label)),
              ],
              selected: {_section},
              onSelectionChanged: (value) =>
                  _navigate(value.firstOrNull ?? _section),
              emptySelectionAllowed: true,
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child:
                _catalogOpen &&
                    !inspecting &&
                    (viewModel.areaSelection == null ||
                        viewModel.areaSelection?.shape == _hiddenArea)
                ? Material(
                    type: MaterialType.transparency,
                    child: LayerCatalogSheet(
                      key: const Key('pane-layer-catalog'),
                      viewModel: viewModel,
                      initialScope: _catalogScope,
                      onZoomToOverlay: (overlay) =>
                          _zoomToOverlay(widget.mapController, overlay),
                      onClose: () => _setCatalogOpen(false),
                    ),
                  )
                : _PaneBody(
                    section: _section,
                    countyCenter: widget.countyCenter,
                    searchQuery:
                        _editingSearch &&
                            _selectionAtSearch == _inspectedFeature &&
                            _areaAtSearch == viewModel.areaSelection?.shape
                        ? widget.searchController.text.trim()
                        : '',
                    hiddenArea: _hiddenArea,
                    onShowArea: () => setState(() => _hiddenArea = null),
                    mapController: widget.mapController,
                    viewModel: viewModel,
                    onWebSearch: widget.onWebSearch,
                    onAddressSelected: (address) {
                      setState(() => _editingSearch = false);
                      widget.onAddressSelected(address);
                    },
                    onPlaceSelected: (place) {
                      setState(() => _editingSearch = false);
                      widget.onPlaceSelected(place);
                    },
                    onOpenCatalog: (scope) => _setCatalogOpen(true, scope),
                  ),
          ),
          if (widget.onAssistant case final open?) ...[
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('open-assistant-button'),
                  onPressed: open,
                  icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                  label: const Text('Ask about the map'),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader({
    required this.mode,
    required this.countyName,
    required this.countySelection,
    required this.canSwitchCounty,
    required this.onOpenSettings,
    this.dense = false,
  });

  final DataMode mode;
  final String countyName;
  final CountySelection? countySelection;
  final bool canSwitchCounty;
  final VoidCallback onOpenSettings;

  /// Whether to drop the mark and the wordmark for want of vertical room.
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        if (!dense) ...[
          Container(
            width: 48,
            height: 48,
            decoration: ShapeDecoration(
              color: theme.colorScheme.primaryContainer,
              shape: const RoundedSuperellipseBorder(
                borderRadius: BorderRadius.all(Radius.circular(16)),
              ),
            ),
            child: Icon(
              Icons.map_outlined,
              color: theme.colorScheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: 14),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!dense) Text('Atlas', style: theme.textTheme.titleLarge),
              if (countySelection case final selection?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: CountyMenuButton(
                    selection: selection,
                    enabled: canSwitchCounty,
                    disabledTooltip:
                        'Finish or pause the snapshot download before '
                        'changing county.',
                  ),
                )
              else
                Text(
                  countyName,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        Tooltip(
          message: mode == DataMode.live
              ? 'Using live county data'
              : 'Using a local snapshot',
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.circle,
                size: 7,
                color: mode == DataMode.live
                    ? theme.colorScheme.primary
                    : theme.colorScheme.secondary,
              ),
              const SizedBox(width: 5),
              Text(
                mode == DataMode.live ? 'Live' : 'Offline',
                style: theme.textTheme.labelMedium,
              ),
            ],
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          key: const Key('open-settings-button'),
          tooltip: 'Settings & About',
          visualDensity: VisualDensity.compact,
          onPressed: onOpenSettings,
          icon: const Icon(Icons.settings_outlined, size: 19),
        ),
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.viewModel,
    this.onEdited,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final GisMapViewModel viewModel;
  final VoidCallback? onEdited;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    // ⌘K is offered only where there is a keyboard to press it on. On a
    // touch platform it would be a hint about a shortcut that does not exist,
    // taking the space where the clear button appears once there is text.
    final showShortcutHint = Theme.of(context).platform == TargetPlatform.macOS;
    return Material(
      elevation: 0,
      shadowColor: Colors.black.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
      child: TextField(
        key: const Key('address-search-field'),
        controller: controller,
        focusNode: focusNode,
        textInputAction: TextInputAction.search,
        onSubmitted: onSubmitted,
        textCapitalization: TextCapitalization.characters,
        onChanged: (value) {
          onEdited?.call();
          viewModel.search(value);
        },
        decoration: InputDecoration(
          hintText: 'Find an address',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: viewModel.isSearching
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : controller.text.isEmpty
              ? (showShortcutHint
                    ? Tooltip(
                        message: 'Press ⌘K to search',
                        child: const Center(widthFactor: 1, child: Text('⌘K')),
                      )
                    : null)
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: () {
                    controller.clear();
                    viewModel.clearSearch();
                    focusNode.requestFocus();
                  },
                  icon: const Icon(Icons.close),
                ),
        ),
      ),
    );
  }
}

class _PaneBody extends StatelessWidget {
  const _PaneBody({
    required this.viewModel,
    required this.mapController,
    required this.onAddressSelected,
    required this.onPlaceSelected,
    this.onOpenCatalog,
    required this.section,
    required this.countyCenter,
    required this.searchQuery,
    required this.hiddenArea,
    required this.onShowArea,
    required this.onWebSearch,
  });

  final LatLng countyCenter;
  final _WorkspaceSection section;
  final String searchQuery;
  final AreaShape? hiddenArea;
  final VoidCallback onShowArea;
  final ValueChanged<Uri> onWebSearch;
  final GisMapViewModel viewModel;
  final MapController mapController;
  final ValueChanged<Address> onAddressSelected;
  final ValueChanged<MapPlaceSuggestion> onPlaceSelected;
  final ValueChanged<CatalogScope?>? onOpenCatalog;

  @override
  Widget build(BuildContext context) {
    if (searchQuery.isNotEmpty) {
      if (viewModel.isSearching ||
          (viewModel.searchResults.isEmpty && viewModel.placeResults.isEmpty)) {
        return ListTile(
          leading: const Icon(Icons.search),
          title: Text(
            searchQuery.length < 2
                ? 'Enter at least two characters'
                : viewModel.isSearching
                ? 'Searching addresses…'
                : viewModel.searchFailed
                ? 'Address search unavailable'
                : 'No matching addresses',
          ),
          trailing: viewModel.searchFailed
              ? TextButton(
                  onPressed: () => viewModel.search(searchQuery),
                  child: const Text('Retry'),
                )
              : null,
          subtitle:
              viewModel.isSearching ||
                  viewModel.searchFailed ||
                  searchQuery.length < 2
              ? null
              : Text(
                  'Try a street name, city, county or coordinates.',
                ),
        );
      }
      return _SearchResults(
        query: searchQuery,
        results: viewModel.searchResults,
        places: viewModel.placeResults,
        stateCode: viewModel.stateCode,
        onSelected: onAddressSelected,
        onPlaceSelected: onPlaceSelected,
      );
    }
    if (viewModel.identifiedOverlay case final identified?) {
      return Align(
        alignment: Alignment.topCenter,
        child: OverlayFeatureInspector(
          identified: identified,
          onClose: viewModel.clearIdentifiedOverlay,
        ),
      );
    }
    if (viewModel.spotXrayReport case final report?) {
      return SpotXrayPanel(
        viewModel: viewModel,
        report: report,
        onClose: viewModel.clearSpotXray,
      );
    }
    if (viewModel.selectedAddress != null || viewModel.selectedParcel != null) {
      return SingleChildScrollView(
        key: const Key('sidebar-property-inspector'),
        child: _SelectionCard(viewModel: viewModel, onWebSearch: onWebSearch),
      );
    }
    if (viewModel.areaSelection case final selection?
        when selection.shape != hiddenArea) {
      return AreaResultsPanel(
        viewModel: viewModel,
        selection: selection,
        onAddressSelected: onAddressSelected,
      );
    }
    return _ToolsContent(
      onShowArea: onShowArea,
      section: section,
      countyCenter: countyCenter,
      mapController: mapController,
      viewModel: viewModel,
      onOpenCatalog: onOpenCatalog,
    );
  }
}

bool _placesFirstForQuery(
  String query, {
  required List<MapPlaceSuggestion> places,
  required List<Address> addresses,
}) {
  if (places.isEmpty) return false;
  if (addresses.isEmpty) return true;
  return !looksLikeStreetAddressQuery(query);
}

bool _submitTopSearchResult({
  required String query,
  required List<MapPlaceSuggestion> places,
  required List<Address> addresses,
  required ValueChanged<Address> onAddressSelected,
  required ValueChanged<MapPlaceSuggestion> onPlaceSelected,
}) {
  if (_placesFirstForQuery(query, places: places, addresses: addresses)) {
    onPlaceSelected(places.first);
    return true;
  }
  if (addresses.isNotEmpty) {
    onAddressSelected(addresses.first);
    return true;
  }
  if (places.isNotEmpty) {
    onPlaceSelected(places.first);
    return true;
  }
  return false;
}

class _SearchResults extends StatelessWidget {
  const _SearchResults({
    required this.results,
    required this.onSelected,
    required this.stateCode,
    this.query = '',
    this.places = const [],
    this.onPlaceSelected,
  });

  final String query;
  final String stateCode;
  final List<Address> results;
  final ValueChanged<Address> onSelected;
  final List<MapPlaceSuggestion> places;
  final ValueChanged<MapPlaceSuggestion>? onPlaceSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (places.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
            child: Text(
              '${results.length} matching ${results.length == 1 ? 'address' : 'addresses'}',
              style: theme.textTheme.labelLarge,
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
              itemCount: results.length,
              itemBuilder: (context, index) =>
                  _addressTile(results[index]),
            ),
          ),
        ],
      );
    }
    final placesSection = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
        child: Text(
          'PLACES & COUNTIES',
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 0.7,
          ),
        ),
      ),
      for (final place in places)
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            key: Key('place-result-${place.id}'),
            leading: CircleAvatar(child: Icon(_placeIcon(place.kind))),
            title: Text(place.title),
            subtitle: Text(place.subtitle),
            trailing: const Icon(Icons.arrow_outward),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            onTap: onPlaceSelected == null ? null : () => onPlaceSelected!(place),
          ),
        ),
    ];
    final addressesSection = <Widget>[
      if (results.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Text(
            '${results.length} matching ${results.length == 1 ? 'address' : 'addresses'}',
            style: theme.textTheme.labelLarge,
          ),
        ),
        for (final address in results) _addressTile(address),
      ],
    ];
    final placesFirst = _placesFirstForQuery(
      query,
      places: places,
      addresses: results,
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
      children: placesFirst
          ? [...placesSection, ...addressesSection]
          : [...addressesSection, ...placesSection],
    );
  }

  Widget _addressTile(Address address) => Material(
    type: MaterialType.transparency,
    child: ListTile(
      key: Key('search-result-${address.sourceId}'),
      leading: const CircleAvatar(child: Icon(Icons.home_work_outlined)),
      title: Text(address.fullAddress),
      subtitle: Text('${address.city}, $stateCode ${address.zipCode}'),
      trailing: const Icon(Icons.arrow_outward),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onTap: () => onSelected(address),
    ),
  );

  static IconData _placeIcon(MapPlaceKind kind) => switch (kind) {
    MapPlaceKind.coordinates => Icons.my_location,
    MapPlaceKind.municipality => Icons.location_city_outlined,
    MapPlaceKind.county => Icons.account_balance_outlined,
    MapPlaceKind.state => Icons.map_outlined,
  };
}

class _ToolsContent extends StatelessWidget {
  const _ToolsContent({
    required this.viewModel,
    required this.mapController,
    this.onOpenCatalog,
    required this.section,
    required this.onShowArea,
    required this.countyCenter,
  });

  final VoidCallback onShowArea;
  final LatLng countyCenter;
  final _WorkspaceSection section;
  final GisMapViewModel viewModel;
  final MapController mapController;
  final ValueChanged<CatalogScope?>? onOpenCatalog;

  @override
  Widget build(BuildContext context) {
    return ListView(
      // Keeps the scroll position while the layer catalogue has the pane, so
      // coming back from it lands on the card that opened it.
      key: PageStorageKey(section),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        if (section == _WorkspaceSection.explore) ...[
          if (viewModel.areaSelection case final area?)
            ListTile(
              key: const Key('reopen-area-results'),
              leading: const Icon(Icons.highlight_alt_outlined),
              title: Text(areaSelectionHeadline(area)),
              trailing: const Icon(Icons.chevron_right),
              onTap: onShowArea,
            ),
          if (viewModel.scanSources != null || viewModel.loadEducation != null)
            ViewDiscoveryPanel(
              key: ObjectKey(viewModel),
              model: viewModel,
              zoomLabel: 'Explore ${viewModel.countyName}',
              zoomHere: () {
                final camera = mapController.camera;
                mapController.move(
                  viewModel.countyExtent.contains(camera.center)
                      ? camera.center
                      : countyCenter,
                  10,
                );
              },
              showPlace: (point) => mapController.move(point, 14),
            ),
          if (viewModel.activeOverlays.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: ActiveLayersCard(
                viewModel: viewModel,
                onZoomToOverlay: (overlay) =>
                    _zoomToOverlay(mapController, overlay),
              ),
            ),
          if (viewModel.portals.isNotEmpty)
            _CatalogCard(viewModel: viewModel, onOpen: onOpenCatalog)
          else if (viewModel.scanSources == null &&
              viewModel.loadEducation == null)
            const ListTile(
              leading: Icon(Icons.explore_outlined),
              title: Text('No discovery sources available'),
              subtitle: Text(
                'Open Layers to view the map layers for this county.',
              ),
            ),
        ],
        if (section == _WorkspaceSection.offline) ...[
          _SectionLabel(label: 'DATA SOURCE', icon: Icons.storage_outlined),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<DataMode>(
              key: const Key('data-mode-control'),
              segments: const [
                ButtonSegment(
                  value: DataMode.live,
                  icon: Icon(Icons.cloud_outlined),
                  label: Text('Live'),
                ),
                ButtonSegment(
                  value: DataMode.offline,
                  icon: Icon(Icons.offline_pin_outlined),
                  label: Text('Offline'),
                ),
              ],
              selected: {viewModel.mode},
              onSelectionChanged: (selection) {
                viewModel.setMode(selection.first);
              },
            ),
          ),
        ],
        if (section == _WorkspaceSection.layers) ...[
          if (viewModel.activeOverlays.isNotEmpty) ...[
            _SectionLabel(label: 'ACTIVE OVERLAYS', icon: Icons.layers),
            const SizedBox(height: 10),
            ActiveLayersCard(
              viewModel: viewModel,
              onZoomToOverlay: (overlay) =>
                  _zoomToOverlay(mapController, overlay),
            ),
            const SizedBox(height: 24),
          ],
          _SectionLabel(label: 'MAP LAYERS', icon: Icons.layers_outlined),
          if (viewModel.parcelSourceLabel != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: viewModel.forgetParcelSource,
                child: const Text('Forget parcel source'),
              ),
            ),
          const SizedBox(height: 10),
          if (viewModel.coverageMessage case final message?) ...[
            _CoverageNotice(message: message),
            const SizedBox(height: 10),
          ],
          Card(
            child: Column(
              children: [
                _LayerSwitch(
                  key: const Key('address-layer-switch'),
                  icon: Icons.home_work_outlined,
                  title: 'Address points',
                  subtitle: viewModel.parcelsAvailable
                      ? (viewModel.parcelSourceLabel == null
                            ? 'Select a marker to inspect its address'
                            : 'From ${viewModel.parcelSourceLabel}')
                      : 'No public address layer covers this county',
                  value: viewModel.addressesVisible,
                  onChanged: viewModel.parcelsAvailable
                      ? viewModel.setAddressesVisible
                      : null,
                ),
                const Divider(height: 1, indent: 58),
                _ParcelLayerSwitch(
                  viewModel: viewModel,
                  mapController: mapController,
                  title: 'Parcel boundaries',
                ),
                const Divider(height: 1, indent: 58),
                _LayerSwitch(
                  key: const Key('alpr-layer-switch'),
                  icon: Icons.videocam_outlined,
                  title: 'License-plate readers',
                  subtitle: viewModel.alprCamerasAvailable
                      ? 'Flock and other ALPRs from OpenStreetMap'
                      : 'Live mode only; not stored in snapshots',
                  value: viewModel.alprCamerasVisible,
                  onChanged: viewModel.alprCamerasAvailable
                      ? viewModel.setAlprCamerasVisible
                      : null,
                ),
                const Divider(height: 1, indent: 58),
                _LayerSwitch(
                  key: const Key('boundary-layer-switch'),
                  icon: Icons.polyline_outlined,
                  title: 'County boundary',
                  subtitle: '${viewModel.countyName} limits',
                  value: viewModel.boundaryVisible,
                  onChanged: viewModel.setBoundaryVisible,
                ),
              ],
            ),
          ),
          if (viewModel.portals.isNotEmpty) ...[
            const SizedBox(height: 24),
            _SectionLabel(
              label: 'COUNTY MAP LAYERS',
              icon: Icons.layers_outlined,
            ),
            const SizedBox(height: 10),
            _CatalogCard(viewModel: viewModel, onOpen: onOpenCatalog),
          ],
          if (viewModel.imageryAvailable) ...[
            const SizedBox(height: 24),
            _SectionLabel(
              label: 'HISTORICAL IMAGERY',
              icon: Icons.satellite_alt_outlined,
            ),
            const SizedBox(height: 10),
            _ImageryCard(viewModel: viewModel),
          ],
        ],
        if (section == _WorkspaceSection.offline) ...[
          if (viewModel.parcelsAvailable) ...[
            const SizedBox(height: 24),
            _SectionLabel(
              label: 'OFFLINE SNAPSHOT',
              icon: Icons.download_outlined,
            ),
            const SizedBox(height: 10),
            _SnapshotCard(viewModel: viewModel),
          ],
          const SizedBox(height: 20),
          _SourceNotice(countyName: viewModel.countyName),
        ],
      ],
    );
  }
}

/// One line describing what the catalogue holds and how it was found.
///
/// The old wording called every wide-area catalogue "statewide", which was
/// never true of the National Weather Service and is misleading in the 49
/// states with no state tier at all. It also could not say that a search was
/// still running, so a county outside the inventoried state read as having
/// nothing rather than as not having looked yet.
String _catalogSummary(
  GisMapViewModel viewModel,
  int localCount,
  int wideCount,
) {
  if (!viewModel.overlaysAvailable) {
    return 'Live mode only; not stored in snapshots';
  }
  final wide = '$wideCount state and federal';
  if (localCount > 0) {
    return '$localCount local and $wide catalogues';
  }
  // "None published locally" is a claim, and it is only true once something
  // has looked. Before that the honest line is that the search has not
  // finished, which is also what the user sees for the first second.
  return switch (viewModel.discoveryStatus) {
    PortalDiscoveryStatus.idle when viewModel.discoveryAvailable =>
      'Looking for local catalogues\u2026',
    PortalDiscoveryStatus.searching => 'Looking for local catalogues\u2026',
    PortalDiscoveryStatus.unavailable =>
      '$wide catalogues; local search unavailable',
    _ => '$wide catalogues; none published locally',
  };
}

/// Entry point to everything the county's catalogues publish.
///
/// The catalogue itself is a sheet rather than another section of this pane:
/// a county publishes hundreds of services, and the control pane is for the
/// handful of layers the app understands.
class _CatalogCard extends StatefulWidget {
  const _CatalogCard({required this.viewModel, this.onOpen});

  final GisMapViewModel viewModel;

  /// Opens the catalogue beside the map. Null pushes it as a sheet.
  final ValueChanged<CatalogScope?>? onOpen;

  @override
  State<_CatalogCard> createState() => _CatalogCardState();
}

class _CatalogCardState extends State<_CatalogCard> {
  @override
  void initState() {
    super.initState();
    _discover();
  }

  @override
  void didUpdateWidget(_CatalogCard old) {
    super.didUpdateWidget(old);
    // Switching county replaces the view model but not this widget, so
    // Flutter reuses this State and [initState] does not run again. Without
    // this, every county after the first would report only its federal tier.
    if (!identical(old.viewModel, widget.viewModel)) {
      _discover();
    }
  }

  /// Asks what else publishes here, once the current frame is done.
  ///
  /// The pane says how many catalogues this county has, so it has to ask
  /// before the user opens anything — otherwise every county outside the
  /// inventoried state reads as having only the federal tier until the sheet
  /// is opened. Deferred past the frame because discovery notifies listeners.
  void _discover() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.viewModel.discoverPortals();
      }
    });
  }

  Future<void> _openModal(
    BuildContext context,
    GisMapViewModel viewModel,
    CatalogScope? scope,
  ) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => FractionallySizedBox(
      heightFactor: 0.9,
      child: LayerCatalogSheet(viewModel: viewModel, initialScope: scope),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final viewModel = widget.viewModel;
    final local = viewModel.portals.where((portal) => !portal.isWideArea);
    final localCount = local.length;
    final wideCount = viewModel.portals.length - localCount;
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            key: const Key('open-layer-catalog'),
            leading: const Icon(Icons.travel_explore_outlined),
            title: const Text('Browse published layers'),
            subtitle: Text(_catalogSummary(viewModel, localCount, wideCount)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => widget.onOpen != null
                ? widget.onOpen!(null)
                : _openModal(context, viewModel, null),
          ),
          if (viewModel.overlaysAvailable && viewModel.portalGroups.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: JurisdictionStackStrip(
                viewModel: viewModel,
                onSelectScope: (scope) => widget.onOpen != null
                    ? widget.onOpen!(scope)
                    : _openModal(context, viewModel, scope),
              ),
            ),
        ],
      ),
    );
  }
}

class _ImageryCard extends StatelessWidget {
  const _ImageryCard({required this.viewModel});

  static const _streetMapId = '__street_map__';

  final GisMapViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (viewModel.isLoadingImagery) {
      return const Card(
        child: ListTile(
          leading: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          title: Text('Loading aerial history…'),
        ),
      );
    }

    final layers = viewModel.imageryLayers;
    final selected = viewModel.selectedImagery;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.history_toggle_off,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        selected == null
                            ? 'Street map'
                            : '${selected.year} aerial imagery',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        viewModel.imageryMessage ??
                            (selected?.description.isNotEmpty == true
                                ? selected!.description
                                : '${layers.length} captures • newest first'),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (layers.isNotEmpty) ...[
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) => DropdownMenu<String>(
                  key: ValueKey(
                    'imagery-year-menu-${selected?.id ?? _streetMapId}',
                  ),
                  width: constraints.maxWidth,
                  initialSelection: selected?.id ?? _streetMapId,
                  label: const Text('Map background'),
                  leadingIcon: const Icon(Icons.photo_library_outlined),
                  dropdownMenuEntries: [
                    const DropdownMenuEntry(
                      value: _streetMapId,
                      label: 'Street map',
                      leadingIcon: Icon(Icons.map_outlined),
                    ),
                    for (final layer in layers)
                      DropdownMenuEntry(
                        value: layer.id,
                        label: '${layer.year} aerial imagery',
                        leadingIcon: const Icon(Icons.satellite_alt_outlined),
                      ),
                  ],
                  onSelected: (value) => viewModel.selectImagery(
                    value == _streetMapId ? null : value,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '${layers.length} ${viewModel.countyName} captures • '
                'most recent first',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label, required this.icon});

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 17, color: scheme.primary),
        const SizedBox(width: 8),
        Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant,
            letterSpacing: 0.7,
          ),
        ),
      ],
    );
  }
}

void _toggleParcelLayer(
  GisMapViewModel viewModel,
  MapController mapController,
  bool enabled,
) {
  final camera = mapController.camera;
  if (enabled && camera.zoom < parcelMinimumZoom) {
    mapController.move(camera.center, parcelMinimumZoom);
  }
  viewModel.setParcelsVisible(enabled);
}

class _ParcelLayerSwitch extends StatelessWidget {
  const _ParcelLayerSwitch({
    required this.viewModel,
    required this.mapController,
    required this.title,
  });

  final GisMapViewModel viewModel;
  final MapController mapController;
  final String title;

  @override
  Widget build(BuildContext context) {
    final source = viewModel.parcelSourceLabel;
    return _LayerSwitch(
      key: const Key('parcel-layer-switch'),
      icon: Icons.grid_4x4_outlined,
      title: title,
      subtitle: !viewModel.parcelsAvailable
          ? 'No public parcel layer covers this county'
          : source == null
          ? 'Tap a parcel to see property details'
          : 'From $source',
      value: viewModel.parcelsVisible,
      onChanged: viewModel.parcelsAvailable
          ? (enabled) => _toggleParcelLayer(viewModel, mapController, enabled)
          : null,
    );
  }
}

class _LayerSwitch extends StatelessWidget {
  const _LayerSwitch({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      value: value,
      onChanged: onChanged,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    );
  }
}

class _SnapshotCard extends StatelessWidget {
  const _SnapshotCard({required this.viewModel});

  final GisMapViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final status = viewModel.snapshotStatus;
    final theme = Theme.of(context);
    final updatedAt = status.updatedAt?.toLocal();
    final updatedLabel = updatedAt == null
        ? 'No offline snapshot yet'
        : 'Updated ${updatedAt.month}/${updatedAt.day}/${updatedAt.year}';

    return Card(
      color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  status.isAvailable
                      ? Icons.check_circle_outline
                      : Icons.cloud_download_outlined,
                  color: theme.colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(updatedLabel, style: theme.textTheme.titleSmall),
                ),
              ],
            ),
            if (status.isAvailable) ...[
              const SizedBox(height: 8),
              Text(
                '${_formatCount(status.addressCount)} addresses  •  '
                '${_formatCount(status.parcelCount)} parcels',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (!status.isImporting) ...[
              const SizedBox(height: 8),
              Text(
                'Download the visible map area, or all of '
                '${viewModel.countyName} where it is small enough to fit. '
                'Each download replaces the offline area.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (status.isImporting) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(value: status.progress),
              const SizedBox(height: 8),
              Text(status.phase, style: theme.textTheme.bodySmall),
            ] else if (status.phase.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(status.phase, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 14),
            if (status.isImporting)
              OutlinedButton.icon(
                key: const Key('cancel-snapshot-button'),
                onPressed: viewModel.cancelSnapshot,
                icon: const Icon(Icons.pause),
                label: const Text('Pause download'),
              )
            else ...[
              FilledButton.tonalIcon(
                key: const Key('download-snapshot-button'),
                onPressed: viewModel.downloadSnapshot,
                icon: const Icon(Icons.download),
                label: Text(
                  status.isAvailable
                      ? 'Replace offline area'
                      : 'Download this area',
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('download-county-button'),
                onPressed: viewModel.downloadCountySnapshot,
                icon: const Icon(Icons.map_outlined),
                label: Text('Download all of ${viewModel.countyName}'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatCount(int value) {
    final digits = '$value';
    return digits.replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),
      (match) => '${match[1]},',
    );
  }
}

/// Says why a county's parcel and address controls are switched off.
///
/// There is no national parcel layer. Most counties in the country are
/// covered by neither a state fabric nor a service of their own, and a map
/// that simply drew nothing would read as broken rather than as empty. What
/// still works is said alongside what does not, because the boundary, the
/// catalogues and every overlay tier are the reason to stay on this county.
class _CoverageNotice extends StatelessWidget {
  const _CoverageNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: const Key('coverage-notice'),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline,
              size: 18,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SourceNotice extends StatelessWidget {
  const _SourceNotice({required this.countyName});

  final String countyName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.info_outline,
          size: 18,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            '$countyName GIS data is approximate and for reference only. '
            'Parcel lines are not legal survey boundaries.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// A street address joined to its city and ZIP, skipping a location the county
/// left blank so the query never trails a stray separator.
String _searchableAddress(String street, String location) =>
    location.isEmpty ? street : '$street, $location';

LatLng _selectionPoint(Address? address, Parcel? parcel) =>
    address?.position ??
    LatLng(
      (parcel!.bounds.north + parcel.bounds.south) / 2,
      (parcel.bounds.east + parcel.bounds.west) / 2,
    );

class _SelectionCard extends StatelessWidget {
  const _SelectionCard({
    required this.viewModel,
    required this.onWebSearch,
    this.compact = false,
    this.onAssistant,
  });

  final bool compact;
  final VoidCallback? onAssistant;

  final GisMapViewModel viewModel;
  final ValueChanged<Uri> onWebSearch;

  @override
  Widget build(BuildContext context) {
    final address = viewModel.selectedAddress;
    final parcel = viewModel.selectedParcel;
    final addressQuery = switch ((address, parcel)) {
      (final address?, _) => _searchableAddress(
        address.fullAddress,
        propertyLocationLine(
          stateCode: viewModel.stateCode,
          city: address.city,
          zipCode: address.zipCode,
        ),
      ),
      (_, final parcel?) when parcel.situsAddress.isNotEmpty =>
        _searchableAddress(
          parcel.situsAddress,
          propertyLocationLine(
            stateCode: viewModel.stateCode,
            city: parcel.city,
            zipCode: parcel.zipCode,
          ),
        ),
      _ => null,
    };
    final clipboardText = propertyClipboardText(
      parcelSourceLabel: viewModel.parcelSourceLabel,
      stateCode: viewModel.stateCode,
      countyName: viewModel.countyName,
      address: address,
      parcel: parcel,
      ownership: viewModel.propertyOwnership,
      ownerLookupStatus: viewModel.ownerLookupStatus,
    );
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(),
      shadowColor: Colors.black.withValues(alpha: 0.15),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (!compact)
                  CircleAvatar(
                    backgroundColor: theme.colorScheme.primaryContainer,
                    child: Icon(
                      address != null
                          ? Icons.home_work_outlined
                          : Icons.grid_4x4_outlined,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                if (!compact) const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    address?.fullAddress ??
                        (parcel?.situsAddress.isNotEmpty == true
                            ? parcel!.situsAddress
                            : viewModel.resolvedSitus?.streetAddress ??
                                  'Parcel ${parcel?.apn ?? ''}'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (!compact && clipboardText != null) ...[
                  _CopyButton(
                    key: const Key('copy-selection-button'),
                    tooltip: 'Copy all details',
                    icon: Icons.copy_all_outlined,
                    text: clipboardText,
                    confirmation: 'Property details copied',
                  ),
                  const SizedBox(width: 4),
                ],
                if (!compact && viewModel.spotXrayAvailable) ...[
                  IconButton(
                    key: const Key('xray-selection-button'),
                    tooltip: 'Inspect layers here',
                    onPressed: () => viewModel.inspectSpot(
                      _selectionPoint(address, parcel),
                    ),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    padding: const EdgeInsets.all(6),
                    icon: const Icon(Icons.radar, size: 18),
                  ),
                  const SizedBox(width: 4),
                ],
                if (!compact && addressQuery != null) ...[
                  _GoogleSearchButton(
                    key: const Key('google-address-search-button'),
                    tooltip: 'Search this address on Google',
                    onPressed: () =>
                        onWebSearch(googleResearchUri(addressQuery)),
                  ),
                  const SizedBox(width: 4),
                ],
                if (!compact)
                  IconButton(
                    tooltip: 'Close details',
                    onPressed: viewModel.clearSelection,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
            if (compact) ...[
              const SizedBox(height: 8),
              Text(
                'APN ${parcel?.apn ?? address?.apn ?? "Not provided"}',
                style: theme.textTheme.bodyMedium,
              ),
              if (viewModel.propertyOwners != null)
                Text(
                  viewModel.propertyOwnership?.ownerName ??
                      switch (viewModel.ownerLookupStatus) {
                        OwnerLookupStatus.loading => 'Looking up owner…',
                        OwnerLookupStatus.unavailable =>
                          'Owner lookup unavailable',
                        OwnerLookupStatus.notFound =>
                          'No published GIS owner match',
                        _ => 'Owner not provided',
                      },
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              Wrap(
                spacing: 8,
                children: [
                  if (onAssistant != null)
                    TextButton.icon(
                      onPressed: onAssistant,
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: const Text('Ask AI'),
                    ),
                  if (viewModel.spotXrayAvailable)
                    TextButton.icon(
                      key: const Key('xray-selection-button'),
                      onPressed: () => viewModel.inspectSpot(
                        _selectionPoint(address, parcel),
                      ),
                      icon: const Icon(Icons.radar),
                      label: const Text('Inspect layers'),
                    ),
                  if (clipboardText != null) ...[
                    _CopyButton(
                      key: const Key('copy-selection-button'),
                      tooltip: 'Copy all details',
                      text: clipboardText,
                      confirmation: 'Property details copied',
                    ),
                    Builder(
                      builder: (context) => TextButton.icon(
                        key: const Key('share-property-button'),
                        onPressed: () => shareProperty(context, clipboardText),
                        icon: const Icon(Icons.ios_share),
                        label: const Text('Share'),
                      ),
                    ),
                  ],
                  if (addressQuery != null)
                    TextButton.icon(
                      key: const Key('google-address-search-button'),
                      onPressed: () =>
                          onWebSearch(googleResearchUri(addressQuery)),
                      icon: const Icon(Icons.travel_explore),
                      label: const Text('Research'),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            if (address != null) ...[
              _LocationDetailRow(
                stateCode: viewModel.stateCode,
                city: address.city,
                zipCode: address.zipCode,
              ),
              if (address.unit.isNotEmpty)
                _DetailRow(label: 'UNIT', value: address.unit),
              if (viewModel.propertyOwners != null)
                _OwnerDetailRow(viewModel: viewModel),
              _ApnDetailRow(
                label: 'PARCEL',
                apn: address.apn,
                placeholder: 'Not linked',
              ),
              _DetailRow(
                label: 'ADDRESS TYPE',
                value: address.addressType.isEmpty
                    ? 'Not provided'
                    : 'County code ${address.addressType}',
              ),
              _DetailRow(label: 'UNITS', value: '${address.numberOfUnits}'),
              _DetailRow(
                label: 'SOURCE',
                value:
                    viewModel.parcelSourceLabel ??
                    '${viewModel.countyName} Address Points',
              ),
            ],
            if (parcel != null) ...[
              if (viewModel.propertyOwners != null)
                _OwnerDetailRow(viewModel: viewModel),
              _ApnDetailRow(label: 'APN', apn: parcel.apn),
              if (parcel.situsAddress.isEmpty &&
                  viewModel.resolvedSitus != null) ...[
                _DetailRow(
                  key: const Key('resolved-situs-row'),
                  label: 'STREET',
                  value: viewModel.resolvedSitus!.formatAddress(
                    viewModel.stateCode,
                  ),
                ),
                _DetailRow(
                  label: 'STREET SOURCE',
                  value: 'California statewide parcel fabric',
                ),
              ] else
                _DetailRow(
                  label: 'STREET',
                  value: parcel.situsAddress.isEmpty
                      ? 'No address on record'
                      : parcel.situsAddress,
                ),
              _LocationDetailRow(
                stateCode: viewModel.stateCode,
                city: parcel.city.isEmpty
                    ? viewModel.resolvedSitus?.city ?? ''
                    : parcel.city,
                zipCode: parcel.zipCode.isEmpty
                    ? viewModel.resolvedSitus?.zipCode ?? ''
                    : parcel.zipCode,
              ),
              _DetailRow(
                label: 'LAND USE',
                value: parcel.landUse.isEmpty ? 'Not provided' : parcel.landUse,
              ),
              _DetailRow(
                label: 'ACREAGE',
                value: parcel.acreage == null
                    ? 'Not provided'
                    : parcel.acreage!.toStringAsFixed(2),
              ),
              _DetailRow(
                label: 'SOURCE',
                value:
                    viewModel.parcelSourceLabel ??
                    '${viewModel.countyName} Assessor',
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _OwnerDetailRow extends StatelessWidget {
  const _OwnerDetailRow({required this.viewModel});

  final GisMapViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = viewModel.ownerLookupStatus;
    final ownership = viewModel.propertyOwnership;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Flex(
        direction: WorkspaceLayout.compactOf(context)
            ? Axis.vertical
            : Axis.horizontal,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 98,
            child: Text(
              'OWNER',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                letterSpacing: 0.5,
              ),
            ),
          ),
          _OwnerValue(
            child: switch (status) {
              OwnerLookupStatus.loading => const Row(
                children: [
                  SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 10),
                  Expanded(child: Text('Looking up public owner record…')),
                ],
              ),
              OwnerLookupStatus.found => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        ownership?.ownerName ?? '',
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (ownership case final owner?
                          when owner.ownerName.isNotEmpty)
                        _CopyButton(
                          key: const Key('copy-owner-button'),
                          tooltip: 'Copy owner name',
                          text: owner.ownerName,
                          confirmation: 'Owner name copied',
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    viewModel.parcelSourceLabel ??
                        ownership?.sourceUri.host ??
                        viewModel.countyName,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              OwnerLookupStatus.notFound => const Text(
                'No published GIS owner match',
              ),
              OwnerLookupStatus.unavailable => _OwnerLookupMessage(
                message: 'GIS owner data unavailable',
                onRetry: viewModel.retryOwnerLookup,
              ),
              OwnerLookupStatus.idle => const Text('Not requested'),
            },
          ),
        ],
      ),
    );
  }
}

class _OwnerValue extends StatelessWidget {
  const _OwnerValue({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) =>
      WorkspaceLayout.compactOf(context) ? child : Expanded(child: child);
}

class _OwnerLookupMessage extends StatelessWidget {
  const _OwnerLookupMessage({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(message)),
        const SizedBox(width: 8),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Retry owner lookup',
          onPressed: onRetry,
          icon: const Icon(Icons.refresh, size: 19),
        ),
      ],
    );
  }
}

class _GoogleSearchButton extends StatelessWidget {
  const _GoogleSearchButton({
    required this.tooltip,
    required this.onPressed,
    super.key,
  });

  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      padding: const EdgeInsets.all(6),
      icon: const Icon(Icons.travel_explore_outlined, size: 18),
    );
  }
}

/// Copies [text] to the clipboard and reports it in a snack bar.
class _CopyButton extends StatelessWidget {
  const _CopyButton({
    required this.tooltip,
    required this.text,
    required this.confirmation,
    this.icon = Icons.copy_outlined,
    super.key,
  });

  final String tooltip;

  /// Exactly what the clipboard receives.
  final String text;

  /// The snack-bar message shown once the copy lands.
  final String confirmation;

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: () => _copy(context),
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      padding: const EdgeInsets.all(6),
      icon: Icon(icon, size: 18),
    );
  }

  Future<void> _copy(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: text));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(confirmation),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
  }
}

/// The assessor parcel number, copyable when the county published one.
class _ApnDetailRow extends StatelessWidget {
  const _ApnDetailRow({
    required this.label,
    required this.apn,
    this.placeholder = 'Not provided',
  });

  /// How this row is titled, which the address and parcel panels word
  /// differently.
  final String label;

  final String apn;

  /// Stands in for an APN the source did not publish.
  final String placeholder;

  @override
  Widget build(BuildContext context) {
    return _DetailRow(
      label: label,
      value: apn.isEmpty ? placeholder : apn,
      trailing: apn.isEmpty
          ? null
          : _CopyButton(
              key: const Key('copy-apn-button'),
              tooltip: 'Copy APN',
              text: apn,
              confirmation: 'APN copied',
            ),
    );
  }
}

/// The city and ZIP line, copyable when either part exists.
class _LocationDetailRow extends StatelessWidget {
  const _LocationDetailRow({
    required this.city,
    required this.zipCode,
    required this.stateCode,
  });

  final String stateCode;

  final String city;
  final String zipCode;

  @override
  Widget build(BuildContext context) {
    final location = propertyLocationLine(
      stateCode: stateCode,
      city: city,
      zipCode: zipCode,
    );
    return _DetailRow(
      label: 'LOCATION',
      value: location.isEmpty ? 'Not provided' : location,
      trailing: location.isEmpty
          ? null
          : _CopyButton(
              key: const Key('copy-location-button'),
              tooltip: 'Copy location',
              text: location,
              confirmation: 'Location copied',
            ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    this.trailing,
    super.key,
  });

  final String label;
  final String value;

  /// An action drawn after the value, such as a copy button.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (WorkspaceLayout.compactOf(context)) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SelectableText(
                    value,
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
                ?trailing,
              ],
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 98,
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                letterSpacing: 0.5,
              ),
            ),
          ),
          Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
          ?trailing,
        ],
      ),
    );
  }
}

class _MapSurface extends StatelessWidget {
  _MapSurface({
    required this.viewModel,
    required this.mapController,
    required this.initialCenter,
    required this.initialBounds,
    required this.countySelection,
    required this.hierarchy,
    required this.onViewportChanged,
    required this.onSelectCrumb,
    required this.onSelectCity,
    required this.enableBaseMap,
    this.compact = false,
    this.onDrawn,
    this.draftArea,
    this.onDraftChanged,
    this.onOpenAreaResults,
    this.overlayPadding = EdgeInsets.zero,
  }) : super(key: GlobalObjectKey(mapController));

  // Keep the map's camera and gestures when docking chat changes the workspace
  // layout. Remounting FlutterMap would apply its initial county bounds again.

  final GisMapViewModel viewModel;
  final MapController mapController;

  /// Where the map opens before the user pans.
  final LatLng initialCenter;

  /// The rectangle framed on open, in preference to [initialCenter].
  final GeoBounds? initialBounds;

  /// Counties the workspace can switch between, when it can switch at all.
  final CountySelection? countySelection;

  /// Resolved administrative hierarchy and switchable jurisdictions.
  final ViewportHierarchy? hierarchy;

  /// Reports the viewport bounds, zoom, and center so hierarchy & sources update.
  final void Function(GeoBounds bounds, double zoom, LatLng center)
  onViewportChanged;

  /// Frames the selected hierarchy breadcrumb.
  final ValueChanged<HierarchyCrumb> onSelectCrumb;

  /// Focuses a city when multiple municipalities overlap the viewport.
  final ValueChanged<CityFocusOption> onSelectCity;

  final bool enableBaseMap;

  final bool compact;
  final ValueChanged<AreaShape>? onDrawn;
  final AreaShape? draftArea;
  final ValueChanged<AreaShape>? onDraftChanged;

  /// Opens the drawn area's address list, where it is not already on screen.
  ///
  /// The desktop layout keeps the list in its side pane and passes nothing.
  final VoidCallback? onOpenAreaResults;

  /// Space reserved around the map for chrome drawn by the parent, such as the
  /// compact layout's floating search bar.
  final EdgeInsets overlayPadding;

  /// Width kept clear on the right of the compact status pills for the
  /// map buttons.
  static const double _compactButtonsGutter = 76;

  /// Whether the map left between the compact chrome fits the button stack.
  bool _roomForMapButtons(BuildContext context) =>
      MediaQuery.sizeOf(context).height - overlayPadding.vertical >=
      MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.5) * 220;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: viewModel.routing?.dragActivity ?? viewModel,
    builder: (context, _) => _buildMap(context),
  );

  Widget _buildMap(BuildContext context) {
    final theme = Theme.of(context);
    final mapColors = theme.extension<MapColors>()!;
    final boundary = viewModel.boundary;
    final initialFit = initialBounds == null
        ? null
        : CameraFit.bounds(
            bounds: LatLngBounds(
              LatLng(initialBounds!.south, initialBounds!.west),
              LatLng(initialBounds!.north, initialBounds!.east),
            ),
            padding: const EdgeInsets.all(32),
          );

    final canvas = Stack(
      children: [
        FlutterMap(
          key: const Key('riverside-map'),
          mapController: mapController,
          options: MapOptions(
            initialCenter: initialCenter,
            initialZoom: 12.4,
            initialCameraFit: initialFit,
            // A phone needs this wider view to navigate across the country.
            minZoom: 2,
            maxZoom: 20,
            // Data coverage controls the layers, not where users can pan.
            cameraConstraint: const CameraConstraint.unconstrained(),
            backgroundColor: theme.colorScheme.surfaceContainer,
            onMapReady: () {
              final camera = mapController.camera;
              _sendViewport(camera);
            },
            onPositionChanged: (camera, _) => _sendViewport(camera),
            onTap: (_, point) => _handleTap(point),
            // A drag draws the rectangle while the area tool is armed, so the
            // gestures that would move the map underneath it are off.
            // Keep north up in every mode so swipes and pinches cannot rotate
            // the map accidentally.
            interactionOptions: viewModel.routing?.dragging == true
                ? const InteractionOptions(flags: InteractiveFlag.none)
                : viewModel.areaSelectMode
                ? const InteractionOptions(
                    flags:
                        InteractiveFlag.all &
                        ~InteractiveFlag.rotate &
                        ~InteractiveFlag.drag &
                        ~InteractiveFlag.flingAnimation &
                        ~InteractiveFlag.pinchMove,
                  )
                : const InteractionOptions(
                    flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                  ),
          ),
          children: [
            if (enableBaseMap && viewModel.selectedImagery == null)
              TileLayer(
                urlTemplate: atlasBasemapTileUrl,
                userAgentPackageName: 'dev.jamiewest.skippy',
                maxNativeZoom: atlasBasemapMaxNativeZoom,
                evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
              ),
            if (enableBaseMap)
              if (viewModel.selectedImagery case final imagery?)
                TileLayer(
                  key: ValueKey('imagery-${imagery.id}'),
                  urlTemplate: imagery.serviceUri.toString(),
                  tileProvider: ArcGisImageTileProvider(),
                  userAgentPackageName: 'dev.jamiewest.skippy',
                  maxNativeZoom: 20,
                  evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
                ),
            // County overlays sit above the basemap and below the boundary,
            // parcels and selection: a layer switched on for context must
            // never hide the property the user is looking at.
            for (final overlay in viewModel.activeOverlays)
              if (overlay.isImagery)
                Opacity(
                  opacity: overlay.opacity,
                  child: TileLayer(
                    key: ValueKey('overlay-${overlay.id}'),
                    urlTemplate: overlay.service.serviceUri.toString(),
                    tileProvider:
                        overlay.service.render == OverlayRender.imageServer
                        ? ArcGisImageTileProvider()
                        : ArcGisExportTileProvider(
                            visibleLayers: overlay.service.layerId == null
                                ? null
                                : [overlay.service.layerId!],
                          ),
                    userAgentPackageName: 'dev.jamiewest.skippy',
                    maxNativeZoom: 20,
                    evictErrorTileStrategy: EvictErrorTileStrategy.dispose,
                    errorTileCallback: (_, _, _) =>
                        viewModel.reportOverlayTileError(overlay),
                  ),
                )
              else ...[
                PolygonLayer(
                  polygons: [
                    for (final feature in overlay.features)
                      for (final ring in feature.rings)
                        _buildPolygon(
                          overlay,
                          ring,
                          overlay.renderer?.symbolFor(feature.attributes),
                        ),
                  ],
                ),
                PolylineLayer(
                  polylines: [
                    for (final feature in overlay.features)
                      for (final path in feature.paths)
                        _buildPolyline(
                          overlay,
                          path,
                          overlay.renderer?.symbolFor(feature.attributes),
                        ),
                  ],
                ),
                CircleLayer(
                  circles: [
                    for (final feature in overlay.features)
                      for (final point in feature.points)
                        _buildCircle(
                          overlay,
                          point,
                          overlay.renderer?.symbolFor(feature.attributes),
                          theme.colorScheme.surface,
                        ),
                  ],
                ),
              ],
            if (viewModel.boundaryVisible && boundary != null)
              PolygonLayer(
                polygons: boundary.rings
                    .map(
                      (ring) => Polygon(
                        points: ring,
                        color: mapColors.boundary.withValues(alpha: 0.05),
                        borderColor: mapColors.boundary,
                        borderStrokeWidth: 3,
                        pattern: StrokePattern.dashed(segments: [8, 6]),
                      ),
                    )
                    .toList(growable: false),
              ),
            if (viewModel.parcelsVisible)
              PolygonLayer(
                polygons: [
                  for (final parcel in viewModel.parcels)
                    for (final ring in parcel.rings)
                      Polygon(
                        points: ring,
                        color:
                            (viewModel.selectedParcel?.sourceId ==
                                        parcel.sourceId
                                    ? mapColors.parcelSelected
                                    : mapColors.parcel)
                                .withValues(alpha: 0.14),
                        borderColor:
                            viewModel.selectedParcel?.sourceId ==
                                parcel.sourceId
                            ? mapColors.parcelSelected
                            : mapColors.parcel.withValues(alpha: 0.82),
                        borderStrokeWidth:
                            viewModel.selectedParcel?.sourceId ==
                                parcel.sourceId
                            ? 3
                            : 1.2,
                      ),
                ],
              ),
            if (viewModel.addressesVisible)
              MarkerClusterLayerWidget(
                options: MarkerClusterLayerOptions(
                  maxZoom: 17,
                  maxClusterRadius: 50,
                  size: const Size(48, 48),
                  padding: const EdgeInsets.all(36),
                  markers: viewModel.addresses
                      .map(
                        (address) => Marker(
                          key: Key('address-marker-${address.sourceId}'),
                          point: address.position,
                          width: 48,
                          height: 48,
                          child: _AddressMarker(
                            stateCode: viewModel.stateCode,
                            address: address,
                            selected:
                                viewModel.selectedAddress?.sourceId ==
                                address.sourceId,
                            onTap: () => viewModel.selectAddress(address),
                          ),
                        ),
                      )
                      .toList(growable: false),
                  builder: (context, markers) =>
                      _ClusterMarker(count: markers.length),
                ),
              ),
            if (viewModel.alprCamerasVisible)
              PolygonLayer(
                polygons: [
                  for (final camera in viewModel.alprCameraList)
                    if (camera.viewCone() case final cone when cone.isNotEmpty)
                      Polygon(
                        points: cone,
                        color: _alprColor(
                          mapColors,
                          camera,
                        ).withValues(alpha: 0.35),
                        borderColor: _alprColor(
                          mapColors,
                          camera,
                        ).withValues(alpha: 0.7),
                        borderStrokeWidth: 2,
                      ),
                ],
              ),
            if (viewModel.alprCamerasVisible)
              MarkerLayer(
                markers: viewModel.alprCameraList
                    .map(
                      (camera) => Marker(
                        key: Key('alpr-marker-${camera.sourceId}'),
                        point: camera.position,
                        width: 24,
                        height: 24,
                        child: _AlprCameraMarker(camera: camera),
                      ),
                    )
                    .toList(growable: false),
              ),
            if (draftArea case final draft?)
              AreaEditLayer(shape: draft, onChanged: onDraftChanged!)
            else if (viewModel.areaSelection case final area?)
              AreaEditLayer(
                shape: area.shape,
                editable: !viewModel.areaSelectMode && draftArea == null,
                onChanged: viewModel.selectArea,
              ),
            if (viewModel.spotXrayReport case final xray?)
              MarkerLayer(
                markers: [
                  Marker(
                    key: const Key('spot-xray-marker'),
                    point: xray.point,
                    width: 36,
                    height: 36,
                    child: Container(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer.withValues(
                          alpha: 0.9,
                        ),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: theme.colorScheme.primary,
                          width: 2.5,
                        ),
                      ),
                      child: Icon(
                        Icons.radar,
                        size: 18,
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            if (viewModel.routing case final routing?)
              RouteMapLayer(
                model: routing,
                editable: !viewModel.areaSelectMode && draftArea == null,
                controller: mapController,
                reserved: overlayPadding,
                managedPanel: compact,
              ),
            if (!compact)
              Scalebar(
                alignment: Alignment.bottomLeft,
                padding: const EdgeInsets.fromLTRB(16, 0, 0, 28),
                length: ScalebarLength.s,
                textStyle: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurface,
                  backgroundColor: theme.colorScheme.surface,
                ),
                strokeWidth: 2,
                lineColor: theme.colorScheme.onSurface,
              ),
            _MapAttribution(
              imagery: viewModel.selectedImagery,
              creditsOpenStreetMapData:
                  viewModel.alprCamerasVisible || viewModel.routing != null,
              countyName: viewModel.countyName,
            ),
          ],
        ),
        // On a phone the buttons give way to a draft being edited and to a
        // sheet tall enough that they would sit on it. They stay otherwise:
        // they are the only zoom a VoiceOver user has.
        if (compact && draftArea == null && _roomForMapButtons(context))
          Positioned(
            right: overlayPadding.right + (compact ? 12 : 18),
            top: overlayPadding.top + (compact ? 12 : 18),
            child: _MapButtons(
              countyName: viewModel.countyName,
              areaSelectActive: viewModel.areaSelectMode,
              onToggleAreaSelect: () =>
                  viewModel.setAreaSelectMode(!viewModel.areaSelectMode),
              onZoomIn: () => mapController.move(
                mapController.camera.center,
                mapController.camera.zoom + 1,
              ),
              onZoomOut: () => mapController.move(
                mapController.camera.center,
                mapController.camera.zoom - 1,
              ),
              onFit: () => _fitBoundary(boundary),
            ),
          ),
        if (!compact ||
            (MediaQuery.sizeOf(context).height - overlayPadding.vertical >= 96 &&
                overlayPadding.bottom <
                    MediaQuery.sizeOf(context).height * .7 &&
                !viewModel.areaSelectMode &&
                draftArea == null))
          Positioned(
            left: overlayPadding.left + 16,
            right: compact
                ? overlayPadding.right + _compactButtonsGutter
                : null,
            top: overlayPadding.top + 16,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight:
                    (MediaQuery.sizeOf(context).height -
                            overlayPadding.vertical -
                            28)
                        .clamp(0.0, double.infinity)
                        .toDouble(),
              ),
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                if (hierarchy case final activeHierarchy?) ...[
                  GeographyBreadcrumbBar(
                    hierarchy: activeHierarchy,
                    onSelectCrumb: onSelectCrumb,
                  ),
                  if ((activeHierarchy.switchableCounties.isNotEmpty &&
                          countySelection != null &&
                          !viewModel.snapshotStatus.isImporting) ||
                      activeHierarchy.switchableCities.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (countySelection != null &&
                            !viewModel.snapshotStatus.isImporting)
                          for (final county
                              in activeHierarchy.switchableCounties)
                            CountySwitchChip(
                              county: county,
                              onPressed: () =>
                                  (countySelection!.onAutoSelect ??
                                          countySelection!.onSelected)
                                      .call(county),
                            ),
                        for (final city in activeHierarchy.switchableCities)
                          CitySwitchChip(
                            city: city,
                            onPressed: () => onSelectCity(city),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                ],
                if (viewModel.isLoadingMap)
                  const _StatusPill(
                    icon: SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    label: 'Loading map data',
                  )
                else if (viewModel.mapMessage case final message?)
                  _StatusPill(
                    icon: const Icon(Icons.zoom_in_map, size: 18),
                    label: message,
                  )
                else if (viewModel.selectedImagery case final imagery?)
                  _StatusPill(
                    icon: const Icon(Icons.satellite_alt_outlined, size: 18),
                    label: '${imagery.year} aerial imagery',
                  ),
                if (_overlayActivity(viewModel.activeOverlays) case (
                  final busy,
                  final label,
                )) ...[
                  const SizedBox(height: 8),
                  _StatusPill(
                    key: const Key('overlay-activity-pill'),
                    icon: busy
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.layers_clear_outlined, size: 18),
                    label: label,
                  ),
                ],
                if (viewModel.alprMessage case final message?) ...[
                  const SizedBox(height: 8),
                  _StatusPill(
                    icon: const Icon(Icons.videocam_off_outlined, size: 18),
                    label: message,
                  ),
                ],
                if (viewModel.spotXrayMode) ...[
                  const SizedBox(height: 8),
                  const _StatusPill(
                    key: Key('spot-xray-mode-pill'),
                    icon: Icon(Icons.radar, size: 18),
                    label: 'Click any spot on the map to inspect its layers',
                  ),
                ],
                  if (onOpenAreaResults case final openResults?)
                    if (viewModel.areaSelection case final area?) ...[
                      const SizedBox(height: 8),
                      _AreaResultsPill(selection: area, onPressed: openResults),
                    ],
                ],
                ),
              ),
            ),
          ),
        if (viewModel.routing case final routing? when !compact)
          Positioned.fill(
            child: RouteBuilderOverlay(
              model: routing,
              padding: overlayPadding,
              near: () => mapController.camera.center,
              onOpen: () => viewModel.setAreaSelectMode(false),
            ),
          ),
        if (viewModel.errorMessage case final error?)
          Positioned(
            left: 16,
            right: 76,
            bottom: 38,
            child: _ErrorBanner(
              message: error,
              onDismiss: viewModel.dismissError,
            ),
          ),
        if (viewModel.areaSelectMode)
          Positioned.fill(
            key: const Key('area-select-overlay'),
            child: AreaSelectOverlay(
              mapController: mapController,
              tool: viewModel.areaTool,
              onToolChanged: viewModel.setAreaTool,
              onDrawn: onDrawn ?? viewModel.selectArea,
              onCancel: () => viewModel.setAreaSelectMode(false),
            ),
          ),
        if (viewModel.isInitializing)
          Positioned.fill(
            child: ColoredBox(
              color: theme.colorScheme.surface.withValues(alpha: 0.82),
              child: const Center(child: CircularProgressIndicator()),
            ),
          ),
      ],
    );
    return Column(
      children: [
        if (!compact)
          _WorkspaceMapToolbar(
            model: viewModel,
            areaActive: viewModel.areaSelectMode,
            countyName: viewModel.countyName,
            setAreaActive: viewModel.setAreaSelectMode,
            onFit: () => _fitBoundary(boundary),
            zoom: (delta) {
              final camera = mapController.camera;
              mapController.move(camera.center, camera.zoom + delta);
            },
          ),
        if (!compact) const Divider(height: 1),
        Expanded(child: canvas),
      ],
    );
  }

  /// Identifies an overlay feature under the tap, or selects a parcel.
  ///
  /// Overlays are offered the tap first: they are what the user just switched
  /// on, and a parcel is still one tap away anywhere they have not drawn.
  void _handleTap(LatLng point) {
    if (viewModel.routing?.acceptMapPoint(point) ?? false) return;
    if (viewModel.spotXrayMode) {
      unawaited(viewModel.inspectSpot(point));
      return;
    }
    // Roughly ten logical pixels of slack, converted to degrees at the
    // current zoom, so a point feature stays tappable at every scale.
    final tolerance = 10 * 360 / (256 * math.pow(2, mapController.camera.zoom));
    if (viewModel.identifyOverlayAt(point, tolerance: tolerance.toDouble())) {
      return;
    }
    viewModel.clearIdentifiedOverlay();
    viewModel.selectParcelAt(point);
  }

  void _sendViewport(MapCamera camera) {
    final visible = camera.visibleBounds;
    final bounds = GeoBounds(
      west: visible.west,
      south: visible.south,
      east: visible.east,
      north: visible.north,
    );
    onViewportChanged(bounds, camera.zoom, camera.center);
    viewModel.updateViewport(bounds, camera.zoom);
  }

  void _fitBoundary(RegionBoundary? boundary) {
    final extent = boundary?.bounds ?? viewModel.countyExtent;
    _fitMapBounds(mapController, extent);
  }

  static Polygon _buildPolygon(
    ActiveOverlay overlay,
    List<LatLng> ring,
    OverlaySymbol? symbol,
  ) {
    final fill = symbol == null
        ? overlay.color.withValues(alpha: 0.18)
        : symbol.fillColor;
    final border = symbol == null ? overlay.color : symbol.strokeColor;
    return Polygon(
      points: ring,
      color: fill == null || fill.a == 0
          ? Colors.transparent
          : fill.withValues(alpha: (fill.a * overlay.opacity).clamp(0.0, 1.0)),
      borderColor: border == null || border.a == 0
          ? Colors.transparent
          : border.withValues(
              alpha: (border.a * overlay.opacity).clamp(0.0, 1.0),
            ),
      borderStrokeWidth: border == null ? 0.0 : (symbol?.strokeWidth ?? 1.6),
      pattern: symbol?.dashed == true
          ? StrokePattern.dashed(segments: const [6, 4])
          : const StrokePattern.solid(),
    );
  }

  static Polyline _buildPolyline(
    ActiveOverlay overlay,
    List<LatLng> path,
    OverlaySymbol? symbol,
  ) {
    final color = symbol?.strokeColor ?? symbol?.fillColor ?? overlay.color;
    return Polyline(
      points: path,
      color: color.withValues(
        alpha: (color.a * overlay.opacity).clamp(0.0, 1.0),
      ),
      strokeWidth: symbol?.strokeWidth ?? 2.4,
      pattern: symbol?.dashed == true
          ? StrokePattern.dashed(segments: const [6, 4])
          : const StrokePattern.solid(),
    );
  }

  static CircleMarker _buildCircle(
    ActiveOverlay overlay,
    LatLng point,
    OverlaySymbol? symbol,
    Color fallbackBorder,
  ) {
    final fill = symbol?.fillColor ?? symbol?.strokeColor ?? overlay.color;
    final hasCustomStroke =
        symbol?.fillColor != null && symbol?.strokeColor != null;
    final border = hasCustomStroke ? symbol!.strokeColor! : fallbackBorder;
    return CircleMarker(
      point: point,
      radius: symbol?.pointRadius ?? 4.0,
      color: fill.withValues(alpha: (fill.a * overlay.opacity).clamp(0.0, 1.0)),
      borderColor: border.withValues(
        alpha: (border.a * overlay.opacity).clamp(0.0, 1.0),
      ),
      borderStrokeWidth: hasCustomStroke ? symbol!.strokeWidth : 1.0,
    );
  }
}

void _fitMapBounds(MapController controller, GeoBounds rawBounds) {
  final latSpan = (rawBounds.north - rawBounds.south).abs();
  final lonSpan = (rawBounds.east - rawBounds.west).abs();
  final bounds = (latSpan < 0.002 || lonSpan < 0.002)
      ? rawBounds.inflate(
          latitude: latSpan < 0.002 ? 0.004 : 0,
          longitude: lonSpan < 0.002 ? 0.004 : 0,
        )
      : rawBounds;
  controller.fitCamera(
    CameraFit.bounds(
      bounds: LatLngBounds(
        LatLng(bounds.south, bounds.west),
        LatLng(bounds.north, bounds.east),
      ),
      padding: const EdgeInsets.all(48),
    ),
  );
}

void _zoomToOverlay(MapController controller, ActiveOverlay overlay) {
  if (overlay.usableExtent case final extent?) {
    _fitMapBounds(controller, extent);
  }
}

class _AddressMarker extends StatelessWidget {
  const _AddressMarker({
    required this.stateCode,
    required this.address,
    required this.selected,
    required this.onTap,
  });

  final String stateCode;
  final Address address;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<MapColors>()!;
    final color = selected ? colors.addressSelected : colors.address;
    return Semantics(
      button: true,
      label: 'View ${address.formatAddress(stateCode)}',
      child: Tooltip(
        message: address.fullAddress,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.24),
                  blurRadius: selected ? 10 : 5,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(
              Icons.home_rounded,
              color: Colors.white,
              size: selected ? 22 : 18,
            ),
          ),
        ),
      ),
    );
  }
}

/// The map color identifying [camera] by vendor.
Color _alprColor(MapColors colors, AlprCamera camera) =>
    camera.isFlock ? colors.alprFlockCamera : colors.alprCamera;

/// A license-plate reader drawn as a dot at its mapped position.
///
/// Facing is carried by the separate field-of-view wedge rather than the
/// marker, so the dot only has to mark the hardware itself.
class _AlprCameraMarker extends StatelessWidget {
  const _AlprCameraMarker({required this.camera});

  final AlprCamera camera;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).extension<MapColors>()!;
    return Semantics(
      label: 'License-plate reader. ${camera.description}',
      child: Tooltip(
        message: camera.description,
        child: Center(
          child: Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: _alprColor(colors, camera),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.24),
                  blurRadius: 4,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MapAttribution extends StatelessWidget {
  const _MapAttribution({
    required this.imagery,
    required this.creditsOpenStreetMapData,
    required this.countyName,
  });

  final ImageryLayer? imagery;

  /// County credited alongside the basemap.
  final String countyName;

  /// Whether an OpenStreetMap data layer is drawn, which ODbL requires
  /// crediting separately from the basemap tiles.
  final bool creditsOpenStreetMapData;

  @override
  Widget build(BuildContext context) {
    final base = imagery == null
        ? '$atlasBasemapAttribution • $countyName GIS'
        : '$countyName GIS • Aerial ${imagery!.year}';
    final credit = creditsOpenStreetMapData
        ? '$base • ALPR data © OpenStreetMap contributors (ODbL)'
        : base;
    return SafeArea(
      child: Align(
        alignment: Alignment.bottomRight,
        child: Material(
          color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.9),
          borderRadius: const BorderRadius.only(topLeft: Radius.circular(8)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Text(credit, style: const TextStyle(fontSize: 11)),
          ),
        ),
      ),
    );
  }
}

class _ClusterMarker extends StatelessWidget {
  const _ClusterMarker({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.primary,
        shape: BoxShape.circle,
        border: Border.all(color: scheme.surface, width: 3),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Center(
        child: Text(
          '$count',
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: scheme.onPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _MapLegend extends StatefulWidget {
  const _MapLegend({required this.model});
  final GisMapViewModel model;

  @override
  State<_MapLegend> createState() => _MapLegendState();
}

class _MapLegendState extends State<_MapLegend> {
  final _menu = MenuController();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final model = widget.model;
    final colors = theme.extension<MapColors>()!;
    final entries = <(String, IconData, Color)>[
      if (model.boundaryVisible)
        ('County boundary', Icons.more_horiz, colors.boundary),
      if (model.addressesVisible)
        ('Address points', Icons.circle, colors.address),
      if (model.parcelsVisible)
        ('Parcel boundaries', Icons.crop_square, colors.parcel),
      if (model.alprCamerasVisible)
        ('License-plate readers', Icons.videocam_outlined, colors.alprCamera),
      if (model.selectedImagery case final imagery?)
        (
          '${imagery.year} aerial imagery',
          Icons.satellite_alt_outlined,
          theme.colorScheme.onSurfaceVariant,
        ),
    ];
    final overlays = model.activeOverlays.reversed.toList();
    return MenuAnchor(
      controller: _menu,
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): _menu.close,
            },
            child: Focus(
              autofocus: true,
              child: Semantics(
                header: true,
                child: Text('Map legend', style: theme.textTheme.titleSmall),
              ),
            ),
          ),
        ),
        if (entries.isEmpty && overlays.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text('Base map only'),
          ),
        for (final (label, icon, color) in entries)
          SizedBox(
            width: 260,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Row(
                children: [
                  Icon(icon, color: color, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(label, style: theme.textTheme.bodyMedium),
                  ),
                ],
              ),
            ),
          ),
        for (final overlay in overlays)
          SizedBox(
            width: 260,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      OverlayLegendSwatch.forOverlay(overlay, size: 16),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          overlay.service.title,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                  if (overlay.namedLegendItems.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 26, top: 4),
                      child: OverlayLegendList(
                        items: overlay.namedLegendItems,
                        maxItems: 10,
                        swatchSize: 13,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
      builder: (_, controller, _) => IconButton(
        tooltip: 'Map legend',
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Icons.format_list_bulleted, size: 19),
      ),
    );
  }
}

class _WorkspaceMapToolbar extends StatelessWidget {
  const _WorkspaceMapToolbar({
    required this.model,
    required this.areaActive,
    required this.countyName,
    required this.setAreaActive,
    required this.zoom,
    required this.onFit,
  });

  final GisMapViewModel model;
  final bool areaActive;
  final String countyName;
  final ValueChanged<bool> setAreaActive;
  final ValueChanged<double> zoom;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surface,
      child: LayoutBuilder(
        builder: (context, size) {
          final labels =
              size.maxWidth >=
              700 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 2);
          Widget tool(
            String label,
            IconData icon,
            bool selected,
            VoidCallback action,
            String tooltip, {
            Key? key,
          }) {
            final style = TextButton.styleFrom(
              minimumSize: const Size(40, 40),
              backgroundColor: selected
                  ? theme.colorScheme.secondaryContainer
                  : null,
              foregroundColor: selected
                  ? theme.colorScheme.onSecondaryContainer
                  : theme.colorScheme.onSurfaceVariant,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
            );
            return Semantics(
              selected: selected,
              child: labels
                  ? Tooltip(
                      message: tooltip,
                      child: TextButton.icon(
                        key: key,
                        style: style,
                        onPressed: action,
                        icon: Icon(icon, size: 17),
                        label: Text(label),
                      ),
                    )
                  : IconButton(
                      key: key,
                      tooltip: tooltip,
                      isSelected: selected,
                      style: style,
                      onPressed: action,
                      icon: Icon(icon, size: 19),
                    ),
            );
          }

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                tool(
                  'Pan',
                  Icons.pan_tool_alt_outlined,
                  !areaActive && !model.spotXrayMode,
                  () {
                    setAreaActive(false);
                    model.setSpotXrayMode(false);
                  },
                  'Pan and inspect the map',
                ),
                const SizedBox(width: 4),
                tool(
                  'Select area',
                  Icons.highlight_alt_outlined,
                  areaActive,
                  () => setAreaActive(!areaActive),
                  areaActive
                      ? 'Cancel area selection'
                      : 'List the addresses in an area',
                  key: const Key('area-select-tool-button'),
                ),
                if (model.spotXray != null) ...[
                  const SizedBox(width: 4),
                  tool(
                    'Inspect spot',
                    Icons.radar,
                    model.spotXrayMode,
                    () => model.setSpotXrayMode(!model.spotXrayMode),
                    model.spotXrayMode
                        ? 'Cancel spot inspection'
                        : 'Inspect all public GIS layers at a spot',
                    key: const Key('spot-xray-tool-button'),
                  ),
                ],
                const Spacer(),
                _MapLegend(model: model),
                if (labels)
                  Tooltip(
                    message: 'Fit $countyName',
                    child: TextButton.icon(
                      onPressed: onFit,
                      icon: const Icon(Icons.center_focus_strong, size: 18),
                      label: const Text('Fit county'),
                    ),
                  )
                else
                  IconButton(
                    tooltip: 'Fit $countyName',
                    onPressed: onFit,
                    icon: const Icon(Icons.center_focus_strong, size: 18),
                  ),
                const SizedBox(height: 20, child: VerticalDivider()),
                IconButton(
                  tooltip: 'Zoom out',
                  onPressed: () => zoom(-1),
                  icon: const Icon(Icons.remove, size: 19),
                ),
                IconButton(
                  tooltip: 'Zoom in',
                  onPressed: () => zoom(1),
                  icon: const Icon(Icons.add, size: 19),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _MapButtons extends StatelessWidget {
  const _MapButtons({
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onFit,
    required this.countyName,
    required this.areaSelectActive,
    required this.onToggleAreaSelect,
  });

  /// County named in the fit-to-boundary tooltip.
  final String countyName;

  /// Whether a drag on the map currently draws a rectangle.
  final bool areaSelectActive;

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onFit;
  final VoidCallback onToggleAreaSelect;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 4,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Zoom in',
            onPressed: onZoomIn,
            icon: const Icon(Icons.add),
          ),
          const Divider(height: 1),
          IconButton(
            tooltip: 'Zoom out',
            onPressed: onZoomOut,
            icon: const Icon(Icons.remove),
          ),
          const Divider(height: 1),
          IconButton(
            tooltip: 'Fit $countyName',
            onPressed: onFit,
            icon: const Icon(Icons.center_focus_strong),
          ),
          const Divider(height: 1),
          IconButton(
            key: const Key('area-select-tool-button'),
            tooltip: areaSelectActive
                ? 'Cancel area selection'
                : 'List the addresses in an area',
            isSelected: areaSelectActive,
            onPressed: onToggleAreaSelect,
            icon: const Icon(Icons.highlight_alt_outlined),
            selectedIcon: const Icon(Icons.highlight_alt),
          ),
        ],
      ),
    );
  }
}

/// The compact layout's way back into the drawn area's address list.
class _AreaResultsPill extends StatelessWidget {
  const _AreaResultsPill({required this.selection, required this.onPressed});

  final AreaSelection selection;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 3,
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: const Key('area-results-pill'),
        borderRadius: BorderRadius.circular(14),
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.list_alt_outlined, size: 18),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  areaSelectionHeadline(selection),
                  style: theme.textTheme.labelLarge,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

/// What the switched-on layers are doing, when it is worth a line on the map.
///
/// Loading comes first, because it is what somebody who just switched a
/// layer on is waiting for. A layer drawing normally says nothing: the map
/// is the answer. A layer with nothing to show, or one that failed, says so,
/// so an unchanged map is never mistaken for a layer still on its way.
(bool, String)? _overlayActivity(List<ActiveOverlay> overlays) {
  final busy = overlays.where((overlay) => overlay.isBusy).toList();
  if (busy.isNotEmpty) {
    return (
      true,
      busy.length == 1
          ? 'Loading ${busy.single.service.title}\u2026'
          : 'Loading ${busy.length} layers\u2026',
    );
  }
  final quiet = [
    for (final overlay in overlays)
      if (overlay.status == OverlayStatus.failed ||
          overlay.status == OverlayStatus.empty)
        overlay,
  ];
  if (quiet.isEmpty) {
    return null;
  }
  if (quiet.length == 1) {
    final overlay = quiet.single;
    return (false, '${overlay.service.title}: ${overlay.statusLabel}');
  }
  return (false, '${quiet.length} layers are not drawing here');
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.icon, required this.label, super.key});

  final Widget icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 3,
      color: theme.colorScheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 6,
      color: scheme.errorContainer,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
        child: Row(
          children: [
            Icon(Icons.error_outline, color: scheme.onErrorContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ),
            IconButton(
              tooltip: 'Dismiss',
              onPressed: onDismiss,
              icon: Icon(Icons.close, color: scheme.onErrorContainer),
            ),
          ],
        ),
      ),
    );
  }
}
