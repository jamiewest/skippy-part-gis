import 'package:riverside_atlas/data/services/household_education.dart';
import 'package:riverside_atlas/data/services/layer_themes.dart';
import 'package:riverside_atlas/ui/features/map/view_models/route_view_model.dart';
import 'package:riverside_atlas/domain/repositories/county_data_sources.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/arcgis_service.dart';
import 'package:riverside_atlas/data/services/arcgis_symbology.dart';
import 'package:riverside_atlas/data/services/overlay_feature_service.dart';
import 'package:riverside_atlas/data/services/place_search_service.dart';
import 'package:riverside_atlas/data/services/snapshot_manager.dart';
import 'package:riverside_atlas/domain/models/address.dart';
import 'package:riverside_atlas/domain/models/alpr_camera.dart';
import 'package:riverside_atlas/domain/models/area_selection.dart';
import 'package:riverside_atlas/ui/features/map/widgets/area_select_overlay.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/models/imagery_layer.dart';
import 'package:riverside_atlas/domain/models/map_place_suggestion.dart';
import 'package:riverside_atlas/domain/models/overlay_symbology.dart';
import 'package:riverside_atlas/domain/models/parcel.dart';
import 'package:riverside_atlas/domain/models/property_ownership.dart';
import 'package:riverside_atlas/domain/models/region_boundary.dart';
import 'package:riverside_atlas/domain/models/situs_address.dart';
import 'package:riverside_atlas/domain/models/snapshot_status.dart';
import 'package:riverside_atlas/domain/models/spot_xray.dart';
import 'package:riverside_atlas/domain/models/us_place.dart';
import 'package:riverside_atlas/domain/models/viewport_hierarchy.dart';
import 'package:riverside_atlas/domain/repositories/gis_repositories.dart';
import 'package:riverside_atlas/ui/features/map/view_models/active_overlay.dart';
import 'package:stream_transform/stream_transform.dart';

/// Runs a live catalogue search over the county the workspace is reading.
///
/// Bound to a county when the workspace is built, so the view model can ask
/// "what else publishes here" without carrying the geography needed to answer
/// it. Null when this build cannot search — the workspace then shows only the
/// catalogues compiled into the registry.
typedef PortalDiscovery = Future<List<GisPortal>> Function();

/// Runs a live catalogue search over the municipalities under the viewport.
///
/// Separate from [PortalDiscovery] because it asks a different question and
/// is asked repeatedly as the map moves, rather than once per county.
typedef PortalPlaceDiscovery =
    Future<List<GisPortal>> Function(GeoBounds viewport);

/// Progress of the live search for catalogues published over this county.
enum PortalDiscoveryStatus {
  /// Not started. Discovery is lazy; the map draws first.
  idle,

  /// Searching ArcGIS Online right now.
  searching,

  /// Finished, having added at least one catalogue.
  found,

  /// Finished, having found nothing that passed the geographic test.
  ///
  /// A real answer, not a failure: plenty of rural counties publish nothing,
  /// and saying so is better than an empty panel that looks broken.
  none,

  /// Could not be run or could not be reached.
  unavailable,
}

/// The user-selected source for map and search results.
enum DataMode {
  /// Read current data from the county's live services.
  live,

  /// Read the last complete local snapshot.
  offline,
}

/// The lowest zoom that loads parcel polygons.
const parcelMinimumZoom = 14.0;

/// The lowest zoom that loads OpenStreetMap license-plate readers.
///
/// Readers are far sparser than addresses or parcels, so this sits well below
/// the property-level gates while still keeping Overpass requests small.
const alprCamerasMinimumZoom = 12.0;

/// How many address rows one drawn rectangle reads.
///
/// The cap belongs to the source rather than to the list: a rectangle over a
/// city centre holds more points than any one request will return, and a
/// selection that hits this is reported as capped rather than presented as the
/// whole rectangle.
const areaSelectionLimit = 2000;

/// Progress of an on-demand public property-owner lookup.
enum OwnerLookupStatus { idle, loading, found, notFound, unavailable }

enum ParcelSourceStatus { configured, searching, detected, notFound, failed }

typedef ParcelSourceResolver =
    Stream<CountyDataSources> Function(
      void Function(int checked, int total) progress,
    );

/// State and commands for one county's map workspace.
final class GisMapViewModel extends ChangeNotifier {
  /// Creates a map view model with live and local repository implementations.
  GisMapViewModel({
    required this.countyName,
    required this.countyExtent,
    required AddressRepository liveAddresses,
    required AddressRepository localAddresses,
    required ParcelRepository liveParcels,
    required ParcelRepository localParcels,
    required this.boundaries,
    required GisSnapshotController snapshotManager,
    required PropertyOwnerRepository? propertyOwners,
    required SitusAddressRepository situsAddresses,
    required this.alprCameras,
    required this.overlayFeatures,
    this.routing,
    this.scanSources,
    this.loadEducation,
    this.imageryCatalog,
    this.layerCatalog,
    this.portalDiscovery,
    this.portalPlaceDiscovery,
    this.viewportPlacesLookup,
    this.spotXray,
    this.placeSearch,
    bool parcelsAvailable = true,
    this.stateCode = 'CA',
    this.resolveParcelSource,
    this.selectParcelSource,
    this.resetParcelSource,
    List<GisPortal> portals = const [],
    List<CityPortals> cities = const [],
  }) : _sources = CountyDataSources(
         liveAddresses: liveAddresses,
         localAddresses: localAddresses,
         liveParcels: liveParcels,
         localParcels: localParcels,
         snapshotManager: snapshotManager,
         propertyOwners: propertyOwners,
         situsAddresses: situsAddresses,
         parcelsAvailable: parcelsAvailable,
       ),
       _portals = List.unmodifiable(portals),
       _cities = List.unmodifiable(cities) {
    _viewportSubscription = _viewportChanges.stream
        .debounce(const Duration(milliseconds: 250))
        .listen(_loadViewport);
    _searchSubscription = _searchChanges.stream
        .debounce(const Duration(milliseconds: 280))
        .listen(_runSearch);
  }

  /// Display name of the county being read, such as `Riverside County, CA`.
  final String countyName;

  final Future<Map<String, Object?>> Function({
    String? sourceUrl,
    int fieldOffset,
    String? topic,
  })?
  scanSources;
  final Future<HouseholdEducation> Function()? loadEducation;
  Map<String, Object?>? _discoveryPage;
  Map<String, Object?>? get discoveryPage =>
      _sourceFocus == _lastScan ? _discoveryPage : null;
  bool get disposed => _disposed;
  bool scanningSources = false;
  String? _lastScan;
  String? _discoveryTopic;
  String? get discoveryTopic => _discoveryTopic;
  bool _pendingTopicScan = false;

  void setDiscoveryTopic(String? topic) {
    final next = DiscoveryTopic.byId(topic)?.id;
    if (_discoveryTopic == next) return;
    _discoveryTopic = next;
    notifyListeners();
    if (next != null &&
        _discoveryPage?['hasMore'] == true &&
        _matchingTopicFindings(next) < 3) {
      if (scanningSources) {
        _pendingTopicScan = true;
      } else {
        unawaited(refreshDiscovery(nextPage: true));
      }
    }
  }

  int _matchingTopicFindings(String topicId) {
    final topic = DiscoveryTopic.byId(topicId);
    if (topic == null) return 0;
    final findings =
        (_discoveryPage?['findings'] as List? ?? const []).whereType<Map>();
    var matches = 0;
    for (final row in findings) {
      final rawThemes = row['themes'];
      final List<String> themes;
      if (rawThemes is List && rawThemes.isNotEmpty) {
        themes = [for (final t in rawThemes) '$t'];
      } else {
        themes =
            CatalogService.fromDiscovery(row)?.themes ??
            themesForLayer(layerName: row['layer']?.toString());
      }
      if (topic.matchesThemes(themes)) {
        matches++;
      }
    }
    return matches;
  }

  String? get _sourceFocus {
    final viewport = _lastViewport;
    if (!overlaysAvailable ||
        viewport == null ||
        (!zoomScope.allowsAutoDiscovery && _areaSelection == null)) {
      return null;
    }
    final b = viewport.bounds;
    return '${zoomScope.name}|'
        '${_areaSelection?.shape.ring.join('|') ?? '${b.west},${b.south},${b.east},${b.north}'}';
  }

  /// Coalesces pans while a bounded discovery page is in flight. A stale
  /// completion can trigger the newest viewport, but cannot publish its rows.
  Future<void> refreshDiscovery({bool nextPage = false}) async {
    final read = scanSources;
    if (read == null || _disposed) return;
    final focus = _sourceFocus;
    if (focus != _lastScan) {
      _discoveryPage = null;
      notifyListeners();
    }
    if (scanningSources || (!nextPage && focus == _lastScan)) return;
    _lastScan = focus;
    if (focus == null) return;
    _pendingTopicScan = false;
    scanningSources = true;
    notifyListeners();
    try {
      // Catalogues often spend the first page listing folders. Continue a
      // small number of pages until there is a usable layer to show.
      final pageLimit = nextPage ? 1 : 3;
      for (var pageIndex = 0; pageIndex < pageLimit; pageIndex++) {
        final page = await read(topic: _discoveryTopic);
        if (_disposed ||
            focus != _sourceFocus ||
            page['status'] == 'focusChanged') {
          break;
        }
        _discoveryPage = page;
        if (page['hasMore'] != true ||
            (page['findings'] as List? ?? const []).isNotEmpty) {
          break;
        }
        notifyListeners();
      }
    } on Object {
      if (focus == _sourceFocus) _discoveryPage = {'status': 'unavailable'};
    } finally {
      scanningSources = false;
      notifyListeners();
      if (!_disposed && focus != _sourceFocus) {
        unawaited(refreshDiscovery());
      } else if (!_disposed &&
          _pendingTopicScan &&
          _discoveryTopic != null &&
          _discoveryPage?['hasMore'] == true &&
          _matchingTopicFindings(_discoveryTopic!) < 3) {
        unawaited(refreshDiscovery(nextPage: true));
      }
    }
  }

  /// Owns route planning independently of county parcel and viewport queries.
  final RouteViewModel? routing;

  /// Whether any public layer publishes parcels and addresses here.
  ///
  /// False for most counties in the country: no state fabric covers them
  /// and they publish no service of their own. The workspace hides the
  /// parcel, address and download controls and says so, rather than leaving
  /// switches that can only ever draw nothing. The boundary, the layer
  /// catalogue and every overlay tier still work.
  bool get parcelsAvailable => _sources.parcelsAvailable;
  CountyDataSources _sources;
  final String stateCode;
  final ParcelSourceResolver? resolveParcelSource;
  final Future<CountyDataSources> Function(CatalogService)? selectParcelSource;
  final Future<CountyDataSources> Function()? resetParcelSource;
  ParcelSourceStatus parcelSourceStatus = ParcelSourceStatus.configured;
  String? get parcelSourceLabel => _sources.parcelSourceLabel;
  int _parcelSourceGeneration = 0;
  bool _parcelSourceStarted = false;
  int _parcelChecked = 0, _parcelTotal = 0;
  bool _choosingParcelSource = false;

  Future<void> discoverParcelSource() async {
    if (_disposed ||
        _mode != DataMode.live ||
        _parcelSourceStarted ||
        resolveParcelSource == null) {
      return;
    }
    _parcelSourceStarted = true;
    final generation = ++_parcelSourceGeneration;
    parcelSourceStatus = ParcelSourceStatus.searching;
    notifyListeners();
    try {
      await for (final sources in resolveParcelSource!((checked, total) {
        if (_disposed || generation != _parcelSourceGeneration) return;
        _parcelChecked = checked;
        _parcelTotal = total;
        notifyListeners();
      })) {
        if (_disposed || generation != _parcelSourceGeneration) return;
        await adoptDataSources(sources);
      }
      if (_disposed || generation != _parcelSourceGeneration) return;
      parcelSourceStatus = parcelSourceLabel != null
          ? ParcelSourceStatus.detected
          : parcelsAvailable
          ? ParcelSourceStatus.configured
          : ParcelSourceStatus.notFound;
    } on Object {
      if (_disposed || generation != _parcelSourceGeneration) return;
      parcelSourceStatus = parcelsAvailable
          ? ParcelSourceStatus.detected
          : ParcelSourceStatus.failed;
    }
    notifyListeners();
  }

  Future<void> adoptDataSources(CountyDataSources sources) async {
    if (_disposed) return;
    // A background refresh must not cancel a download or replace its scope.
    if (snapshotManager.isImporting) return;
    _sources = sources;
    _viewportGeneration++;
    _resetSearch();
    _areaSelectionGeneration++;
    _clearSpotXrayState();
    _addresses = const [];
    _parcels = const [];
    _areaSelection = null;
    _isLoadingMap = false;
    clearSelection();
    parcelSourceStatus = sources.parcelSourceLabel == null
        ? ParcelSourceStatus.configured
        : ParcelSourceStatus.detected;
    final current = _sources;
    final status = await snapshotManager.status();
    if (_disposed || !identical(current, _sources)) return;
    _snapshotStatus = status;
    if (_mode == DataMode.offline && !status.isAvailable) _mode = DataMode.live;
    notifyListeners();
    _refreshLastViewport();
  }

  Future<String> useAsParcelSource(CatalogService service) async {
    if (selectParcelSource == null || _mode != DataMode.live) {
      return 'Parcel selection is available in live mode';
    }
    if (_choosingParcelSource || snapshotManager.isImporting) {
      return 'Finish the current source change or snapshot download first';
    }
    _choosingParcelSource = true;
    final generation = ++_parcelSourceGeneration;
    try {
      final sources = await selectParcelSource!(service);
      if (_disposed || generation != _parcelSourceGeneration) {
        return 'Source selection cancelled';
      }
      await adoptDataSources(sources);
      return 'Using ${sources.parcelSourceLabel}';
    } on Object catch (error) {
      if (!_disposed && generation == _parcelSourceGeneration) {
        parcelSourceStatus = parcelsAvailable
            ? (parcelSourceLabel == null
                  ? ParcelSourceStatus.configured
                  : ParcelSourceStatus.detected)
            : ParcelSourceStatus.failed;
        notifyListeners();
      }
      return error is StateError ? error.message : '$error';
    } finally {
      _choosingParcelSource = false;
    }
  }

  Future<void> forgetParcelSource() async {
    if (resetParcelSource == null ||
        _choosingParcelSource ||
        snapshotManager.isImporting) {
      return;
    }
    ++_parcelSourceGeneration;
    _parcelSourceStarted = true; // Forget lasts for this workspace session.
    await adoptDataSources(await resetParcelSource!());
  }

  /// The rectangle enclosing the county being read.
  final GeoBounds countyExtent;

  /// Live county address access.
  AddressRepository get liveAddresses => _sources.liveAddresses;

  /// Local snapshot address access.
  AddressRepository get localAddresses => _sources.localAddresses;

  /// Live county parcel access.
  ParcelRepository get liveParcels => _sources.liveParcels;

  /// Local snapshot parcel access.
  ParcelRepository get localParcels => _sources.localParcels;

  /// County boundary access.
  final BoundaryRepository boundaries;

  /// Snapshot lifecycle commands.
  GisSnapshotController get snapshotManager => _sources.snapshotManager;

  /// On-demand public property owner access.
  PropertyOwnerRepository? get propertyOwners =>
      _mode == DataMode.live ? _sources.propertyOwners : null;

  /// County historical imagery catalog access, when the county publishes one.
  ///
  /// Only two counties in this build have an aerial history wired up. The rest
  /// hide the imagery control rather than offer an empty year list.
  final ImageryCatalogRepository? imageryCatalog;

  /// Statewide street-address resolution for parcels with no situs on record.
  SitusAddressRepository get situsAddresses => _sources.situsAddresses;

  /// Crowdsourced OpenStreetMap license-plate reader access.
  final AlprCameraRepository alprCameras;

  /// Geometry access for county overlay layers.
  final OverlayFeatureRepository overlayFeatures;

  /// County map-catalogue access, when this build can list catalogues.
  final LayerCatalogRepository? layerCatalog;

  /// Live search for catalogues this build has no registry entry for.
  ///
  /// This is what makes the layer panel work outside the one state whose
  /// offline inventory has been run. Null disables it; the registry tiers
  /// still list.
  final PortalDiscovery? portalDiscovery;

  /// Live search for the catalogues the municipalities on screen publish.
  ///
  /// Null disables it. This is what makes a city's own layers appear as the
  /// map reaches the city, rather than only when the city happens to rank
  /// highly in a county-wide search.
  final PortalPlaceDiscovery? portalPlaceDiscovery;

  /// Cached runtime lookup of municipalities intersecting a viewport.
  final List<UsPlace> Function(GeoBounds viewport)? viewportPlacesLookup;

  /// Multi-agency spot inspection across active layers and portals.
  final SpotXrayRepository? spotXray;

  /// Keyless nationwide place search supplement (such as TIGERweb).
  final PlaceSearchRepository? placeSearch;

  final List<GisPortal> _portals;

  /// Catalogues found live, keyed by [GisPortal.aliasKey].
  ///
  /// A map rather than a list because two searches write here — the county's
  /// and the viewport's — and they find overlapping sets. Keyed on the alias
  /// so one server found under two names is one entry, and insertion-ordered
  /// so the county's answer keeps the ranking it was given.
  final Map<String, GisPortal> _discovered = {};
  GeoBounds? _lastPlaceSearch;
  bool _searchingPlaces = false;
  PortalDiscoveryStatus _discoveryStatus = PortalDiscoveryStatus.idle;
  final List<CityPortals> _cities;
  Set<String> _visibleCityNames = const {};
  List<CityFocusOption> _visibleCityOptions = const [];
  String? _focusedCityName;
  final Map<String, List<CatalogService>> _catalogue = {};
  final Map<String, String> _portalMessages = {};
  final Set<String> _unreadablePortals = {};
  final Set<String> _loadingPortals = {};
  final Map<String, List<CatalogService>> _sublayers = {};
  final Set<String> _loadingSublayers = {};
  final Map<String, String> _sublayerMessages = {};
  final List<ActiveOverlay> _activeOverlays = [];

  final StreamController<_ViewportRequest> _viewportChanges =
      StreamController<_ViewportRequest>();
  final _searchChanges = StreamController<(String, int)>();
  late final StreamSubscription<_ViewportRequest> _viewportSubscription;
  late final StreamSubscription<(String, int)> _searchSubscription;

  DataMode _mode = DataMode.live;
  bool _addressesVisible = false;
  bool _parcelsVisible = false;
  bool _boundaryVisible = true;
  bool _alprCamerasVisible = false;
  bool _areaSelectMode = false;
  bool _spotXrayMode = false;
  AreaTool _areaTool = AreaTool.rectangle;
  bool _isInitializing = true;
  bool _isLoadingMap = false;
  bool _isSearching = false;
  bool _searchFailed = false;
  bool _isLoadingImagery = true;
  String? _errorMessage;
  String? _mapMessage;
  RegionBoundary? _boundary;
  List<Address> _addresses = const [];
  List<Parcel> _parcels = const [];
  List<Address> _searchResults = const [];
  List<MapPlaceSuggestion> _placeResults = const [];
  SpotXrayReport? _spotXrayReport;
  List<AlprCamera> _alprCameraList = const [];
  String? _alprMessage;
  List<ImageryLayer> _imageryLayers = const [];
  ImageryLayer? _selectedImagery;
  String? _imageryMessage;
  Address? _selectedAddress;
  Parcel? _selectedParcel;
  SitusAddress? _resolvedSitus;
  PropertyOwnership? _propertyOwnership;
  OwnerLookupStatus _ownerLookupStatus = OwnerLookupStatus.idle;
  SnapshotStatus _snapshotStatus = SnapshotStatus.empty;
  _ViewportRequest? _lastViewport;
  AreaSelection? _areaSelection;

  int _viewportGeneration = 0;
  int _searchGeneration = 0;
  int _ownerLookupGeneration = 0;
  int _areaSelectionGeneration = 0;
  int _spotXrayGeneration = 0;
  bool _disposed = false;

  /// The active live or offline mode.
  DataMode get mode => _mode;

  /// Whether address points are visible.
  bool get addressesVisible => _addressesVisible;

  /// Whether parcel boundaries are visible.
  bool get parcelsVisible => _parcelsVisible;

  /// Whether the county boundary is visible.
  bool get boundaryVisible => _boundaryVisible;

  /// Whether OpenStreetMap license-plate readers are visible.
  bool get alprCamerasVisible => _alprCamerasVisible;

  /// Whether a drag on the map draws a rectangle instead of panning.
  bool get areaSelectMode => _areaSelectMode;

  /// The rectangle last drawn on the map, and the addresses inside it.
  AreaSelection? get areaSelection => _areaSelection;

  /// Whether the license-plate reader layer can be turned on right now.
  ///
  /// The layer reads OpenStreetMap live and is not part of the offline
  /// snapshot, so offline mode has nothing to show.
  bool get alprCamerasAvailable => _mode == DataMode.live;

  /// Whether startup data is loading.
  bool get isInitializing => _isInitializing;

  /// Whether visible map features are loading.
  bool get isLoadingMap => _isLoadingMap;

  /// Whether an address search is active.
  bool get isSearching => _isSearching;

  /// Whether the publisher could not answer the current address query.
  bool get searchFailed => _searchFailed;

  /// Whether the historical imagery catalog is loading.
  bool get isLoadingImagery => _isLoadingImagery;

  /// A recoverable error for the current task.
  String? get errorMessage => _errorMessage;

  /// A short map guidance message.
  String? get mapMessage => _mapMessage;

  /// The active county boundary.
  RegionBoundary? get boundary => _boundary;

  /// Address points in the current viewport.
  List<Address> get addresses => _addresses;

  /// Parcels in the current viewport.
  List<Parcel> get parcels => _parcels;

  /// Current address search suggestions.
  List<Address> get searchResults => _searchResults;

  /// Current nationwide place, county, state, or coordinate suggestions.
  List<MapPlaceSuggestion> get placeResults => _placeResults;

  /// Whether multi-agency spot inspection is configured and online.
  bool get spotXrayAvailable => spotXray != null && overlaysAvailable;

  /// Whether clicking the map inspects all covering GIS layers at that point.
  bool get spotXrayMode => _spotXrayMode;

  /// Active or most recent "What covers this spot?" X-ray report.
  SpotXrayReport? get spotXrayReport => _spotXrayReport;

  /// License-plate readers in the current viewport.
  List<AlprCamera> get alprCameraList => _alprCameraList;

  /// A recoverable OpenStreetMap message.
  String? get alprMessage => _alprMessage;

  /// County aerial captures, newest year first.
  List<ImageryLayer> get imageryLayers => _imageryLayers;

  /// The imagery currently rendered below feature overlays.
  ///
  /// Null means the street map background, which is the startup default.
  ImageryLayer? get selectedImagery => _selectedImagery;

  /// A recoverable catalog message.
  String? get imageryMessage => _imageryMessage;

  /// Whether this county has an aerial-imagery history in this build.
  bool get imageryAvailable => imageryCatalog != null;

  /// Why parcels and addresses are unavailable, or null when they are not.
  String? get coverageMessage =>
      parcelSourceStatus == ParcelSourceStatus.searching && !parcelsAvailable
      ? (_parcelTotal == 0
            ? 'Looking for a parcel layer…'
            : 'Looking for a parcel layer… ($_parcelChecked of $_parcelTotal checked)')
      : parcelSourceStatus == ParcelSourceStatus.failed && !parcelsAvailable
      ? 'Parcel discovery is unavailable. Browse published layers to select a source.'
      : parcelsAvailable
      ? null
      : 'No public layer this build knows of publishes parcels or '
            'addresses for $countyName. Its boundary and map layers still '
            'work.';

  /// The street address resolved for a parcel that publishes none.
  ///
  /// Null whenever the selected parcel already carries a situs address, no
  /// address is on record for it, or the lookup has not answered yet.
  SitusAddress? get resolvedSitus => _resolvedSitus;

  /// The selected address.
  Address? get selectedAddress => _selectedAddress;

  /// The selected parcel.
  Parcel? get selectedParcel => _selectedParcel;

  /// The current public property ownership match.
  PropertyOwnership? get propertyOwnership => _propertyOwnership;

  /// Progress of the selected address's owner lookup.
  OwnerLookupStatus get ownerLookupStatus => _ownerLookupStatus;

  /// Local snapshot availability and progress.
  SnapshotStatus get snapshotStatus => _snapshotStatus;

  /// Loads boundary and snapshot metadata.
  Future<void> initialize() async {
    final initialSources = _sources;
    // initialize is called from the screen's initState; notify after mounting.
    unawaited(Future<void>.microtask(discoverParcelSource));
    try {
      final results = await Future.wait<Object>([
        boundaries.getCountyBoundary(),
        snapshotManager.status(),
      ]);
      _boundary = results[0] as RegionBoundary;
      if (identical(initialSources, _sources)) {
        _snapshotStatus = results[1] as SnapshotStatus;
      }
      if (imageryCatalog case final catalog?) {
        try {
          _imageryLayers = await catalog.list(coverage: _boundary!.bounds);
          _imageryMessage = _imageryLayers.isEmpty
              ? 'No imagery covers $countyName right now.'
              : null;
        } on Object {
          _imageryMessage = 'Historical imagery catalog is unavailable.';
        }
      }
    } on Object {
      _errorMessage =
          '$countyName GIS is unavailable. Check your connection and retry.';
    } finally {
      _isLoadingImagery = false;
      _isInitializing = false;
      notifyListeners();
    }
  }

  /// Selects a dated aerial layer, or the street map when [itemId] is null.
  void selectImagery(String? itemId) {
    _selectedImagery = null;
    if (itemId != null) {
      for (final layer in _imageryLayers) {
        if (layer.id == itemId) {
          _selectedImagery = layer;
          break;
        }
      }
    }
    notifyListeners();
  }

  /// Schedules visible feature queries for [bounds] at [zoom].
  void updateViewport(GeoBounds bounds, double zoom) {
    final request = _ViewportRequest(bounds: bounds, zoom: zoom);
    _lastViewport = request;
    _viewportChanges.add(request);
  }

  /// The most catalogues a county's panel holds from live search.
  ///
  /// Both searches write to one set, so the bound belongs here rather than
  /// on either of them. Past this the chip row is a list nobody reads.
  static const _maximumDiscovered = 24;

  /// Below this zoom no city catalogue is offered: a county-wide view
  /// intersects every city in the county, and the chip row would drown the
  /// county's own tier under dozens of cities.
  static const _cityCatalogZoom = 10.0;

  /// Current camera zoom, or `null` before the map reports a viewport.
  double? get currentZoom => _lastViewport?.zoom;

  /// Administrative hierarchy depth unlocked by the current zoom level.
  MapZoomScope get zoomScope => _areaSelection != null
      ? MapZoomScope.city
      : MapZoomScope.forZoom(_lastViewport?.zoom);

  /// Municipalities overlapping the local viewport at city zoom.
  List<CityFocusOption> get visibleCities =>
      List.unmodifiable(_visibleCityOptions);

  /// Explicitly focused municipality name when 2+ cities are visible.
  String? get focusedCityName => _focusedCityName;

  /// Focuses city-tier portals on [cityName], or clears focus when null.
  void setFocusedCity(String? cityName) {
    final normalized = cityName?.trim();
    final next = (normalized == null || normalized.isEmpty) ? null : normalized;
    if (_focusedCityName == next) return;
    _focusedCityName = next;
    notifyListeners();
  }

  /// Recomputes which cities the viewport is over.
  ///
  /// Returns whether the set changed. Deliberately does not notify: this runs
  /// from the debounced viewport listener, which notifies once for the whole
  /// update. Notifying from [updateViewport] instead would fire during the
  /// map's own build — `onPositionChanged` is called from it — which the
  /// framework rejects as a build-during-build.
  bool _refreshVisibleCities(_ViewportRequest request) {
    final visible = <String>{};
    final optionsByName = <String, CityFocusOption>{};
    if (request.zoom >= _cityCatalogZoom) {
      for (final city in _cities) {
        if (city.bounds.intersects(request.bounds)) {
          visible.add(city.name);
          optionsByName.putIfAbsent(
            city.name.toLowerCase(),
            () => CityFocusOption(name: city.name, bounds: city.bounds),
          );
        }
      }
      if (viewportPlacesLookup case final lookup?) {
        for (final place in lookup(request.bounds)) {
          optionsByName.putIfAbsent(
            place.name.toLowerCase(),
            () => CityFocusOption(name: place.name, bounds: place.bounds),
          );
        }
      }
      for (final portal in _discovered.values) {
        if (portal.tier == PortalTier.city &&
            portal.coverage != null &&
            portal.coverage!.intersects(request.bounds)) {
          final name = _cleanCityLabel(portal.publisher);
          if (name.isNotEmpty) {
            optionsByName.putIfAbsent(
              name.toLowerCase(),
              () => CityFocusOption(name: name, bounds: portal.coverage!),
            );
          }
        }
      }
    }
    final nextOptions = List<CityFocusOption>.unmodifiable(optionsByName.values);
    var focusCleared = false;
    if (_focusedCityName != null &&
        !optionsByName.containsKey(_focusedCityName!.toLowerCase())) {
      _focusedCityName = null;
      focusCleared = true;
    }
    final namesChanged = !setEquals(visible, _visibleCityNames);
    final optionsChanged = !listEquals(nextOptions, _visibleCityOptions);
    if (!namesChanged && !optionsChanged && !focusCleared) {
      return false;
    }
    _visibleCityNames = visible;
    _visibleCityOptions = nextOptions;
    return true;
  }

  static String _cleanCityLabel(String publisher) => publisher
      .replaceFirst(
        RegExp(r'^(City|Town|Village)\s+of\s+', caseSensitive: false),
        '',
      )
      .trim();

  /// Schedules address suggestions for [query].
  void search(String query) {
    _resetSearch();
    if (query.trim().length >= 2) {
      _isSearching = true;
      _searchChanges.add((query, _searchGeneration));
    }
    notifyListeners();
  }

  /// Clears search results without changing the selected feature.
  void clearSearch() {
    _resetSearch();
    notifyListeners();
  }

  void _resetSearch() {
    _searchGeneration++;
    _searchResults = const [];
    _placeResults = const [];
    _isSearching = false;
    if (_searchFailed &&
        _errorMessage == 'Address search is unavailable right now.') {
      _errorMessage = null;
    }
    _searchFailed = false;
  }

  /// Selects [address] and clears a parcel selection.
  void selectAddress(Address address) {
    _identifiedOverlay = null;
    _clearSpotXrayState();
    _selectedAddress = address;
    _selectedParcel = null;
    _resetSearch();
    _propertyOwnership = null;
    _resolvedSitus = null;
    _ownerLookupStatus = propertyOwners == null
        ? OwnerLookupStatus.idle
        : OwnerLookupStatus.loading;
    notifyListeners();
    final generation = ++_ownerLookupGeneration;
    if (propertyOwners case final owners?) {
      unawaited(_lookupOwner(owners.lookupAddress(address), generation));
    }
  }

  /// Discards the saved value and checks the selected property again.
  void retryOwnerLookup() {
    final address = _selectedAddress;
    final parcel = _selectedParcel;
    final owners = propertyOwners;
    if (owners == null || (address == null && parcel == null)) {
      return;
    }
    _propertyOwnership = null;
    _ownerLookupStatus = OwnerLookupStatus.loading;
    notifyListeners();
    final generation = ++_ownerLookupGeneration;
    final lookup = address != null
        ? owners.refreshAddress(address)
        : owners.refreshParcel(parcel!);
    unawaited(_lookupOwner(lookup, generation));
  }

  /// Selects a parcel at [point] when the parcel layer is enabled.
  Future<void> selectParcelAt(LatLng point) async {
    if (!_parcelsVisible) {
      return;
    }
    final generation = ++_ownerLookupGeneration;
    final repository = switch (_mode) {
      DataMode.live => liveParcels,
      DataMode.offline => localParcels,
    };
    final parcel = await repository.hitTest(point);
    if (parcel != null && generation == _ownerLookupGeneration) {
      _identifiedOverlay = null;
      _clearSpotXrayState();
      _selectedParcel = parcel;
      _selectedAddress = null;
      _propertyOwnership = null;
      _resolvedSitus = null;
      _ownerLookupStatus = propertyOwners == null
          ? OwnerLookupStatus.idle
          : OwnerLookupStatus.loading;
      notifyListeners();
      if (propertyOwners case final owners?) {
        unawaited(_lookupOwner(owners.lookupParcel(parcel), generation));
      }
      unawaited(_resolveSitus(parcel, point, generation));
    }
  }

  /// Fills in the street address of a parcel whose county publishes none.
  ///
  /// The lookup uses the point the user clicked rather than the parcel's
  /// centre, because a centre computed from a bounding box can land outside an
  /// L-shaped parcel, and rather than the parcel number, because assessor
  /// number formatting differs between a county's own layer and the statewide
  /// one. A failure here is silent: it costs a supplementary line, not the
  /// selection.
  Future<void> _resolveSitus(
    Parcel parcel,
    LatLng point,
    int generation,
  ) async {
    if (parcel.situsAddress.isNotEmpty || _mode == DataMode.offline) {
      return;
    }
    try {
      final situs = await situsAddresses.lookupAt(point);
      if (generation != _ownerLookupGeneration) {
        return;
      }
      _resolvedSitus = situs;
      notifyListeners();
    } on Object {
      // Leave the parcel showing what its own county published.
    }
  }

  /// The rectangle the map is currently showing, once it has reported one.
  ///
  /// Null until the first viewport arrives. The assistant needs this to
  /// answer "circle the middle of what I am looking at" without inventing a
  /// centre, which is why it is exposed rather than kept private.
  GeoBounds? get visibleExtent => _lastViewport?.bounds;

  /// The shape the area tool draws.
  AreaTool get areaTool => _areaTool;

  /// Chooses the shape the area tool draws.
  ///
  /// A rectangle is what a drag naturally makes; a circle is what a question
  /// about surroundings means. Kept on the model rather than in the overlay
  /// so the choice survives the tool being disarmed and re-armed, and so the
  /// assistant can draw either without going through the pointer.
  void setAreaTool(AreaTool value) {
    if (_areaTool == value) {
      return;
    }
    _areaTool = value;
    notifyListeners();
  }

  /// Arms or disarms the area tool.
  ///
  /// While it is armed a drag on the map draws a shape instead of panning
  /// the map, so the tool disarms itself as soon as one has been drawn: a
  /// mode that stays on is a map that has stopped panning for no visible
  /// reason.
  void setAreaSelectMode(bool value) {
    if (_areaSelectMode == value) {
      return;
    }
    _areaSelectMode = value;
    if (value) {
      _spotXrayMode = false;
    }
    notifyListeners();
  }

  /// Arms or disarms multi-agency spot inspection on map tap.
  void setSpotXrayMode(bool value) {
    if (value && !spotXrayAvailable) {
      return;
    }
    if (_spotXrayMode == value) {
      return;
    }
    _spotXrayMode = value;
    if (value) {
      _areaSelectMode = false;
    }
    notifyListeners();
  }

  /// Runs or continues a multi-agency "What covers this spot?" check at [point].
  Future<SpotXrayReport> inspectSpot(
    LatLng point, {
    bool continuePrevious = false,
  }) async {
    _spotXrayMode = false;
    _identifiedOverlay = null;
    _selectedAddress = null;
    _selectedParcel = null;
    _propertyOwnership = null;
    _resolvedSitus = null;
    _ownerLookupStatus = OwnerLookupStatus.idle;
    _ownerLookupGeneration++;

    if (!spotXrayAvailable) {
      final unavailable = SpotXrayReport(
        point: point,
        status: SpotXrayStatus.unavailable,
        countyName: countyName,
        message: 'Spot inspection requires live mode.',
      );
      _spotXrayReport = unavailable;
      notifyListeners();
      return unavailable;
    }

    final generation = ++_spotXrayGeneration;
    _spotXrayReport = continuePrevious && _spotXrayReport != null
        ? _spotXrayReport!.copyWith(status: SpotXrayStatus.loading, message: null)
        : SpotXrayReport(
            point: point,
            status: SpotXrayStatus.loading,
            countyName: countyName,
          );
    notifyListeners();

    try {
      if (_discoveryStatus == PortalDiscoveryStatus.idle) {
        await discoverPortals();
      }
      if (_disposed ||
          generation != _spotXrayGeneration ||
          !spotXrayAvailable) {
        return _spotXrayReport ??
            SpotXrayReport(point: point, status: SpotXrayStatus.unavailable);
      }
      final seeds = <CatalogService>[
        for (final overlay in _activeOverlays) overlay.service,
        for (final list in _catalogue.values) ...list,
        for (final row
            in (_discoveryPage?['findings'] as List? ?? const []).whereType<Map>())
          ?CatalogService.fromDiscovery(row),
      ];
      final report = await spotXray!.inspectSpot(
        point: point,
        portals: portals,
        seedServices: seeds,
        countyName: countyName,
        continuePrevious: continuePrevious,
      );
      if (_disposed || generation != _spotXrayGeneration) {
        return report;
      }
      _spotXrayReport = report;
      notifyListeners();
      return report;
    } on Object {
      final unavailable = SpotXrayReport(
        point: point,
        status: SpotXrayStatus.unavailable,
        countyName: countyName,
        message: 'Public sources could not be queried for this spot.',
      );
      if (!_disposed && generation == _spotXrayGeneration) {
        _spotXrayReport = unavailable;
        notifyListeners();
      }
      return unavailable;
    }
  }

  /// Dismisses any active spot X-ray report and disarms spot mode.
  void clearSpotXray() {
    _spotXrayGeneration++;
    if (_spotXrayReport == null && !_spotXrayMode) {
      return;
    }
    _spotXrayReport = null;
    _spotXrayMode = false;
    notifyListeners();
  }

  void _clearSpotXrayState() {
    _spotXrayGeneration++;
    _spotXrayMode = false;
    _spotXrayReport = null;
  }

  /// Reads every published address point inside [shape].
  ///
  /// The area is read from the address source directly rather than from what
  /// the map has drawn, so the answer does not depend on the address layer
  /// being switched on or on the area being fully in view.
  Future<void> selectArea(AreaShape shape) async {
    _areaSelectMode = false;
    _clearSpotXrayState();
    _resetSearch();
    _identifiedOverlay = null;
    if (_selectedAddress != null || _selectedParcel != null) clearSelection();
    final generation = ++_areaSelectionGeneration;
    final pending = AreaSelection(
      shape: shape,
      status: AreaSelectionStatus.loading,
    );
    _areaSelection = pending;
    unawaited(refreshDiscovery());
    notifyListeners();
    final repository = switch (_mode) {
      DataMode.live => liveAddresses,
      DataMode.offline => localAddresses,
    };
    try {
      final found = await repository.queryViewport(
        shape.bounds,
        limit: areaSelectionLimit,
      );
      if (generation != _areaSelectionGeneration) {
        return;
      }
      // A source queries by envelope, and an offline snapshot stores whole
      // tiles, so both can answer with points outside the shape. For a circle
      // the envelope is the enclosing square, so this is what makes the
      // answer a circle's rather than the square's.
      final inside = [
        for (final address in found)
          if (shape.contains(address.position)) address,
      ]..sort(_byStreetOrder);
      _areaSelection = pending.copyWith(
        status: AreaSelectionStatus.ready,
        addresses: inside,
        truncated: found.length >= areaSelectionLimit,
      );
    } on Object {
      if (generation != _areaSelectionGeneration) {
        return;
      }
      _areaSelection = pending.copyWith(
        status: AreaSelectionStatus.failed,
        message: _mode == DataMode.live
            ? 'The addresses here could not be read. Retry, or download a '
                  'snapshot and work offline.'
            : 'The local snapshot could not be read.',
      );
    } finally {
      if (generation == _areaSelectionGeneration) {
        notifyListeners();
      }
    }
  }

  /// Reads the last drawn area again.
  void retryAreaSelection() {
    if (_areaSelection case final selection?) {
      unawaited(selectArea(selection.shape));
    }
  }

  /// Discards the drawn rectangle and its address list.
  void clearAreaSelection() {
    _areaSelectionGeneration++;
    _areaSelection = null;
    unawaited(refreshDiscovery());
    notifyListeners();
  }

  /// The overlay feature the user last tapped, if any.
  OverlayIdentification? get identifiedOverlay => _identifiedOverlay;
  OverlayIdentification? _identifiedOverlay;

  /// Identifies the topmost active overlay feature under [point].
  ///
  /// Returns whether one was found, so the caller can fall back to selecting
  /// a parcel. Overlays win the tap because they are what the user just
  /// switched on, and they are searched newest first — the last overlay
  /// enabled is the one drawn on top.
  ///
  /// [tolerance] is a degree radius around the tap, sized by the caller from
  /// the current zoom: a point feature is a single coordinate and could
  /// otherwise never be hit.
  bool identifyOverlayAt(LatLng point, {required double tolerance}) {
    for (final overlay in _activeOverlays.reversed) {
      if (overlay.isImagery) {
        continue;
      }
      for (final feature in overlay.features) {
        if (!feature.hitTest(point, tolerance: tolerance)) {
          continue;
        }
        _identifiedOverlay = OverlayIdentification(
          title: overlay.service.title,
          color:
              overlay.renderer?.symbolFor(feature.attributes)?.badgeColor ??
              overlay.swatchColor,
          feature: feature,
        );
        _clearSpotXrayState();
        // Release the previous property and invalidate any pending owner lookup.
        clearSelection();
        return true;
      }
    }
    return false;
  }

  /// Dismisses the identified overlay feature.
  void clearIdentifiedOverlay() {
    if (_identifiedOverlay == null) {
      return;
    }
    _identifiedOverlay = null;
    notifyListeners();
  }

  /// Clears the current address or parcel detail.
  void clearSelection() {
    _selectedAddress = null;
    _selectedParcel = null;
    _propertyOwnership = null;
    _resolvedSitus = null;
    _ownerLookupStatus = OwnerLookupStatus.idle;
    _ownerLookupGeneration++;
    notifyListeners();
  }

  /// Changes the current data source.
  Future<void> setMode(DataMode mode) async {
    if (mode == DataMode.offline && !_snapshotStatus.isAvailable) {
      _errorMessage = 'Download a snapshot before using offline mode.';
      notifyListeners();
      return;
    }
    if (_mode == mode) {
      return;
    }
    _mode = mode;
    _resetSearch();
    clearSelection();
    _clearSpotXrayState();
    _errorMessage = null;
    _addresses = const [];
    _parcels = const [];
    // The drawn list came from the other source and is no longer what this
    // one would answer, so it is dropped rather than left to look current.
    _areaSelectionGeneration++;
    _areaSelection = null;
    if (!alprCamerasAvailable) {
      _alprCamerasVisible = false;
      _alprCameraList = const [];
      _alprMessage = null;
    }
    notifyListeners();
    // Coming back online is the first chance to answer a question offline
    // mode declined to ask. Not awaited: the mode switch is what the user
    // pressed, and the catalogue list can fill in behind it.
    unawaited(discoverPortals());
    unawaited(discoverParcelSource());
    if (_lastViewport case final viewport?) {
      await _loadViewport(viewport);
    }
  }

  /// Shows or hides address points.
  void setAddressesVisible(bool value) {
    _addressesVisible = value;
    if (!value) {
      _addresses = const [];
    }
    _refreshLastViewport();
  }

  /// Shows or hides parcel boundaries.
  void setParcelsVisible(bool value) {
    _parcelsVisible = value;
    if (!value) {
      _parcels = const [];
      _selectedParcel = null;
    }
    _refreshLastViewport();
  }

  /// Shows or hides OpenStreetMap license-plate readers.
  void setAlprCamerasVisible(bool value) {
    _alprCamerasVisible = value;
    if (!value) {
      _alprCameraList = const [];
      _alprMessage = null;
    }
    _refreshLastViewport();
  }

  /// Shows or hides the county boundary.
  void setBoundaryVisible(bool value) {
    _boundaryVisible = value;
    notifyListeners();
  }

  /// Downloads or resumes an offline snapshot of the whole county.
  ///
  /// Large counties hold more features than one snapshot accepts and are
  /// refused with a count, which is the honest answer: the alternative is a
  /// silently partial copy that reads as complete offline.
  Future<void> downloadCountySnapshot() => _download(countyExtent);

  /// Downloads or resumes an offline snapshot of the current map area.
  Future<void> downloadSnapshot() async {
    final viewport = _lastViewport;
    if (viewport == null) {
      _errorMessage = 'Move the map to the area you want available offline.';
      notifyListeners();
      return;
    }
    await _download(viewport.bounds);
  }

  Future<void> _download(GeoBounds region) async {
    // A county with no parcel or address layer has nothing to snapshot, and
    // the download path would otherwise reach a service with no endpoint to
    // page. The control is hidden as well; this is the guard behind it.
    final coverage = coverageMessage;
    if (coverage != null) {
      _errorMessage = coverage;
      notifyListeners();
      return;
    }
    if (snapshotManager.isImporting) {
      return;
    }
    _errorMessage = null;
    try {
      await snapshotManager.download(
        region: region,
        onProgress: (status) {
          _snapshotStatus = status;
          notifyListeners();
        },
      );
      _snapshotStatus = await snapshotManager.status();
    } on SnapshotCancelledException {
      _snapshotStatus = (await snapshotManager.status()).copyWith(
        phase: 'Download paused. Update to resume.',
      );
    } on SnapshotIncompleteException catch (error) {
      _snapshotStatus = (await snapshotManager.status()).copyWith(
        phase: 'Update incomplete. Try again to resume.',
      );
      _errorMessage =
          'The download covered ${_formatCount(error.storedCount)} of '
          '${_formatCount(error.expectedCount)} features, so the offline copy '
          'was not activated. Try again to finish it.';
    } on SnapshotAreaTooLargeException catch (error) {
      _snapshotStatus = await snapshotManager.status();
      _errorMessage =
          'This area holds ${_formatCount(error.featureCount)} features. '
          'Zoom in to snapshot ${_formatCount(error.limit)} or fewer.';
    } on Object {
      _snapshotStatus = (await snapshotManager.status()).copyWith(
        phase: 'Update paused. Try again to resume.',
      );
      _errorMessage = 'The snapshot update stopped before activation.';
    }
    notifyListeners();
  }

  /// Pauses the snapshot after the current network batch.
  void cancelSnapshot() {
    snapshotManager.cancel();
    _snapshotStatus = _snapshotStatus.copyWith(phase: 'Pausing download…');
    notifyListeners();
  }

  /// Clears the current error message.
  void dismissError() {
    _errorMessage = null;
    notifyListeners();
  }

  Future<void> _loadViewport(_ViewportRequest request) async {
    final generation = ++_viewportGeneration;
    _isLoadingMap = true;
    _mapMessage = null;
    _refreshVisibleCities(request);
    notifyListeners();
    // Not awaited: what publishes here is a question about the panel, and
    // the map must never wait on it.
    unawaited(_discoverPlaces(request));
    unawaited(refreshDiscovery());

    try {
      final addressRepository = switch (_mode) {
        DataMode.live => liveAddresses,
        DataMode.offline => localAddresses,
      };
      final parcelRepository = switch (_mode) {
        DataMode.live => liveParcels,
        DataMode.offline => localParcels,
      };
      final futures = <Future<Object>>[
        if (_addressesVisible && request.zoom >= 15)
          addressRepository.queryViewport(request.bounds)
        else
          Future.value(<Address>[]),
        if (_parcelsVisible && request.zoom >= parcelMinimumZoom)
          parcelRepository.queryViewport(request.bounds)
        else
          Future.value(<Parcel>[]),
        _alprCamerasFor(request, generation),
      ];
      final results = await Future.wait(futures);
      if (generation != _viewportGeneration) {
        return;
      }
      _addresses = results[0] as List<Address>;
      _parcels = results[1] as List<Parcel>;
      _alprCameraList = results[2] as List<AlprCamera>;
      routing?.observeCameras(_alprCameraList);
      unawaited(_reloadOverlays(request));
      if ((_addressesVisible && request.zoom < 15) ||
          (_parcelsVisible && request.zoom < parcelMinimumZoom)) {
        _mapMessage = 'Zoom in to explore property-level data';
      } else if (_addresses.length >= 2000 || _parcels.length >= 2000) {
        _mapMessage = 'More than 2,000 features here. Zoom in for detail.';
      }
      _errorMessage = null;
    } on Object {
      if (generation == _viewportGeneration) {
        _errorMessage = _mode == DataMode.live
            ? 'Map data could not be loaded. Retry or use an offline snapshot.'
            : 'The local snapshot could not be read.';
      }
    } finally {
      if (generation == _viewportGeneration) {
        _isLoadingMap = false;
        notifyListeners();
      }
    }
  }

  /// Resolves the license-plate readers to draw for [request].
  ///
  /// OpenStreetMap is a third-party service, so its failures are reported
  /// through [alprMessage] and never take the county layers down with them.
  Future<List<AlprCamera>> _alprCamerasFor(
    _ViewportRequest request,
    int generation,
  ) async {
    if (!_alprCamerasVisible || !alprCamerasAvailable) {
      _setAlprMessage(null, generation);
      return const [];
    }
    if (request.zoom < alprCamerasMinimumZoom) {
      _setAlprMessage('Zoom in to load license-plate readers.', generation);
      return const [];
    }
    try {
      final cameras = await alprCameras.queryViewport(request.bounds);
      _setAlprMessage(null, generation);
      return cameras;
    } on Object {
      _setAlprMessage(
        'OpenStreetMap camera data is unavailable right now.',
        generation,
      );
      return const [];
    }
  }

  void _setAlprMessage(String? message, int generation) {
    if (generation == _viewportGeneration) {
      _alprMessage = message;
    }
  }

  Future<void> _runSearch((String, int) request) async {
    final (query, generation) = request;
    if (generation != _searchGeneration) return;
    final trimmed = query.trim();
    final localPlaces = searchLocalPlaces(trimmed, activeStateCode: stateCode);
    if (localPlaces.isNotEmpty) {
      _placeResults = localPlaces;
    }

    var addressFailed = false;
    final repository = switch (_mode) {
      DataMode.live => liveAddresses,
      DataMode.offline => localAddresses,
    };
    final addressFuture = repository.search(query).catchError((Object _) {
      addressFailed = true;
      return const <Address>[];
    });
    final livePlacesFuture = (_mode == DataMode.live && placeSearch != null)
        ? placeSearch!
              .searchPlaces(trimmed, preferredStateCode: stateCode)
              .catchError((Object _) => const <MapPlaceSuggestion>[])
        : Future.value(const <MapPlaceSuggestion>[]);

    try {
      final results = await Future.wait<Object>([
        addressFuture,
        livePlacesFuture,
      ]);
      if (generation != _searchGeneration) return;
      final addresses = results[0] as List<Address>;
      final livePlaces = results[1] as List<MapPlaceSuggestion>;

      final mergedPlaces = <MapPlaceSuggestion>[];
      final seen = <String>{};
      for (final place in [...localPlaces, ...livePlaces]) {
        final key = '${place.kind.name}|${place.title.toLowerCase()}';
        if (seen.add(key)) {
          mergedPlaces.add(place);
          if (mergedPlaces.length >= 6) break;
        }
      }
      _placeResults = List.unmodifiable(mergedPlaces);
      _searchResults = addresses;
      _searchFailed = addressFailed;
      _errorMessage = addressFailed && _placeResults.isEmpty
          ? 'Address search is unavailable right now.'
          : null;
    } finally {
      if (generation == _searchGeneration) {
        _isSearching = false;
        notifyListeners();
      }
    }
  }

  Future<void> _lookupOwner(
    Future<PropertyOwnership?> lookup,
    int generation,
  ) async {
    try {
      final result = await lookup;
      if (generation != _ownerLookupGeneration) {
        return;
      }
      _propertyOwnership = result;
      _ownerLookupStatus = result == null
          ? OwnerLookupStatus.notFound
          : OwnerLookupStatus.found;
    } on Object {
      if (generation != _ownerLookupGeneration) {
        return;
      }
      _propertyOwnership = null;
      _ownerLookupStatus = OwnerLookupStatus.unavailable;
    }
    notifyListeners();
  }

  void _refreshLastViewport() {
    notifyListeners();
    if (_lastViewport case final viewport?) {
      _viewportChanges.add(viewport);
    }
  }

  // --- County map catalogue ------------------------------------------------

  /// Every catalogue offered where the map is right now.
  ///
  /// Narrowest coverage first, and by coverage rather than by where the
  /// entry came from: local catalogues — registered, then the cities the
  /// viewport is over, then whatever the live search found — before state
  /// agencies, before federal ones. A state agency found live is still
  /// narrower than the National Weather Service, and somebody looking for a
  /// city's zoning map should not scroll past either to reach it.
  ///
  /// City and discovered portals come and go as the map moves. A registered
  /// city is gated on its own boundary; a discovered publisher on the extents
  /// its items advertise. Both answer the same question — is this publisher
  /// worth offering here — and both are why panning into a city makes its
  /// catalogue appear.
  List<GisPortal> get portals {
    final viewport = _lastViewport?.bounds;
    final scope = zoomScope;
    final gateByZoom = _lastViewport != null && _areaSelection == null;
    final focusedCity =
        gateByZoom && scope == MapZoomScope.city ? _focusedCityName : null;
    final seen = <String>{};
    final local = <GisPortal>[];
    final state = <GisPortal>[];
    final national = <GisPortal>[];
    void offer(GisPortal portal, {String? cityName}) {
      if (gateByZoom && !scope.allowsTier(portal.tier)) {
        return;
      }
      if (focusedCity != null &&
          portal.tier == PortalTier.city &&
          !_cityMatchesFocus(portal, focusedCity, cityName: cityName)) {
        return;
      }
      if (viewport != null && !portal.coversViewport(viewport)) {
        return;
      }
      if (!seen.add(portal.root.toLowerCase())) {
        return;
      }
      switch (portal.tier) {
        case PortalTier.statewide:
          state.add(portal);
        case PortalTier.national:
          national.add(portal);
        case PortalTier.countyPortal:
        case PortalTier.city:
        case PortalTier.partner:
          local.add(portal);
      }
    }

    for (final portal in _portals) {
      offer(portal);
    }
    for (final city in _cities) {
      if (_visibleCityNames.contains(city.name)) {
        for (final portal in city.portals) {
          offer(portal, cityName: city.name);
        }
      }
    }
    _discovered.values.forEach(offer);
    return List.unmodifiable([...local, ...state, ...national]);
  }

  static bool _cityMatchesFocus(
    GisPortal portal,
    String focusName, {
    String? cityName,
  }) {
    final target = focusName.trim().toLowerCase();
    if (cityName != null && cityName.trim().toLowerCase() == target) {
      return true;
    }
    final cleaned = _cleanCityLabel(portal.publisher).toLowerCase();
    return cleaned == target || portal.publisher.toLowerCase().contains(target);
  }

  /// [portals] grouped by publisher, one entry per source in the panel.
  ///
  /// In [portals]' order, so local publishers still come before state and
  /// federal ones. A registered root the inventory counted no services on —
  /// Riverside's vector tile server — is left out of a group that has other
  /// roots: it can only add a request and, if it fails, a warning about a
  /// server that had nothing to offer.
  List<PortalGroup> get portalGroups {
    final groups = <String, List<GisPortal>>{};
    for (final portal in portals) {
      groups.putIfAbsent(PortalGroup.keyOf(portal), () => []).add(portal);
    }
    return [
      for (final members in groups.values)
        PortalGroup(
          portals: List.unmodifiable(
            members.length > 1 && members.any(_wasCounted)
                ? members.where(_wasCounted)
                : members,
          ),
        ),
    ];
  }

  static bool _wasCounted(GisPortal portal) =>
      portal.isDiscovered || portal.serviceCount > 0;

  /// Progress of the live search for catalogues published over this county.
  PortalDiscoveryStatus get discoveryStatus => _discoveryStatus;

  /// Catalogues the live search added, in the order it ranked them.
  List<GisPortal> get discoveredPortals =>
      List.unmodifiable(_discovered.values);

  /// Whether this build can search for catalogues it has no registry entry for.
  bool get discoveryAvailable => portalDiscovery != null;

  /// Searches for catalogues published over this county, once per session.
  ///
  /// Deliberately not called from [initialize]: it is dozens of requests to
  /// ArcGIS Online, several of them guesses that are meant to fail, and none
  /// of them are needed before the map draws. The layer panel is what wants
  /// the answer, so opening it is what asks for it.
  ///
  /// Never throws and never leaves the workspace worse than it found it. A
  /// county whose search fails still has its registry tiers.
  Future<void> discoverPortals() async {
    final discovery = portalDiscovery;
    // Offline mode has no overlays to draw, so searching for more of them is
    // network traffic for a panel that is disabled. The status stays idle, so
    // switching back to live still searches.
    if (discovery == null ||
        !overlaysAvailable ||
        _discoveryStatus != PortalDiscoveryStatus.idle) {
      return;
    }
    _discoveryStatus = PortalDiscoveryStatus.searching;
    notifyListeners();
    try {
      final found = await discovery();
      _discoveryStatus = _remember(found) == 0
          ? PortalDiscoveryStatus.none
          : PortalDiscoveryStatus.found;
    } on Object {
      _discoveryStatus = PortalDiscoveryStatus.unavailable;
    } finally {
      notifyListeners();
    }
  }

  /// Searches for catalogues the municipalities under [viewport] publish.
  ///
  /// Runs off the debounced viewport, so it must be cheap when nothing has
  /// changed. Three guards make it so: it is skipped below the zoom at which
  /// a municipality is what the user is looking at, skipped while the last
  /// search is still running, and skipped when the map has only zoomed
  /// further into ground already searched. Everything past those is the
  /// service's own per-municipality cache and session budget.
  ///
  /// Silent: this does not move [discoveryStatus], which reports whether the
  /// *county* has been searched. The panel's counts come from [portals] and
  /// update on their own when something is found.
  Future<void> _discoverPlaces(_ViewportRequest request) async {
    final discovery = portalPlaceDiscovery;
    if (discovery == null ||
        !overlaysAvailable ||
        _searchingPlaces ||
        request.zoom < _cityCatalogZoom ||
        (_lastPlaceSearch?.encloses(request.bounds) ?? false)) {
      return;
    }
    _searchingPlaces = true;
    try {
      final found = await discovery(request.bounds);
      _lastPlaceSearch = request.bounds;
      final added = _remember(found);
      final citiesChanged = _lastViewport != null
          ? _refreshVisibleCities(_lastViewport!)
          : false;
      if (added > 0 || citiesChanged) {
        notifyListeners();
      }
    } on Object {
      // A municipality search that fails changes nothing the user can see.
      // The county tiers and everything already found stay exactly as they
      // were, which is the whole point of keeping this off the map's path.
    } finally {
      _searchingPlaces = false;
    }
  }

  /// Adds whatever in [found] is new, and answers how many that was.
  ///
  /// Matched on [GisPortal.aliasKey] rather than on the root, because a
  /// search finds a server under whichever name it was published under.
  /// Riverside is registered as `gis.countyofriverside.us` and answers as
  /// `gis1.` too; listing both would put every Riverside layer in the panel
  /// twice. Where the registry already has an entry, the registry wins — it
  /// was read and verified, and this was matched minutes ago.
  int _remember(List<GisPortal> found) {
    final known = {
      for (final portal in _portals) portal.aliasKey,
      for (final city in _cities)
        for (final portal in city.portals) portal.aliasKey,
    };
    var added = 0;
    for (final portal in found) {
      if (_discovered.length >= _maximumDiscovered) {
        break;
      }
      if (known.contains(portal.aliasKey) ||
          _discovered.containsKey(portal.aliasKey)) {
        continue;
      }
      _discovered[portal.aliasKey] = portal;
      added++;
    }
    return added;
  }

  /// Services listed from [portal], empty until [openPortal] has read it.
  List<CatalogService> servicesIn(GisPortal portal) =>
      _catalogue[portal.root] ?? const [];

  /// Whether [portal] is being read right now.
  bool isLoadingPortal(GisPortal portal) =>
      _loadingPortals.contains(portal.root);

  /// Why [portal] could not be listed, when it could not.
  String? portalMessage(GisPortal portal) => _portalMessages[portal.root];

  /// Whether reading [portal] failed, as opposed to finding it empty.
  bool portalUnreadable(GisPortal portal) =>
      _unreadablePortals.contains(portal.root);

  /// Reads every catalogue in [group] at once.
  Future<void> openGroup(PortalGroup group) =>
      Future.wait([for (final portal in group.portals) openPortal(portal)]);

  /// Whether any catalogue in [group] is being read right now.
  bool isLoadingGroup(PortalGroup group) => group.portals.any(isLoadingPortal);

  /// Whether every catalogue in [group] has been read or has failed.
  bool isGroupRead(PortalGroup group) => group.portals.every(
    (portal) =>
        _catalogue.containsKey(portal.root) ||
        _unreadablePortals.contains(portal.root),
  );

  /// The services of every catalogue in [group], each listed once.
  ///
  /// One server answering on two names — Riverside's `gis.` and `gis1.` — is
  /// two roots in the registry, and lists the same service from both. The
  /// first root to list it keeps it, so the row's id, and any overlay
  /// already switched on from it, stay stable.
  List<CatalogService> servicesInGroup(PortalGroup group) {
    final seen = <String>{};
    return [
      for (final portal in group.portals)
        for (final service in servicesIn(portal))
          if (seen.add(
            '${portal.aliasKey}|${service.name.toLowerCase()}|${service.type}',
          ))
            service,
    ];
  }

  /// Overlays currently switched on, drawn in list order.
  List<ActiveOverlay> get activeOverlays => List.unmodifiable(_activeOverlays);

  /// Whether county overlays can be read right now.
  ///
  /// Overlays are read from the county's live services and are deliberately
  /// not part of an offline snapshot — the redistribution terms differ per
  /// publisher. Offline mode therefore has nothing to draw, exactly as the
  /// license-plate reader layer does.
  bool get overlaysAvailable => _mode == DataMode.live;

  /// Whether [service] is switched on.
  bool isOverlayActive(CatalogService service) =>
      _activeOverlays.any((overlay) => overlay.id == service.id);

  /// Reads [portal]'s service list, once per session.
  ///
  /// Catalogues are read when the user opens one rather than on a county
  /// switch: Riverside publishes 54 folders across seven roots, and walking
  /// them all up front would be a hundred requests before the map draws.
  Future<void> openPortal(GisPortal portal) async {
    final catalog = layerCatalog;
    if (catalog == null ||
        _catalogue.containsKey(portal.root) ||
        _loadingPortals.contains(portal.root)) {
      return;
    }
    _loadingPortals.add(portal.root);
    _portalMessages.remove(portal.root);
    _unreadablePortals.remove(portal.root);
    notifyListeners();
    try {
      _catalogue[portal.root] = await catalog.listServices(portal);
      if (_catalogue[portal.root]!.isEmpty) {
        _portalMessages[portal.root] =
            'This catalogue publishes no map layers.';
      }
    } on Object {
      _unreadablePortals.add(portal.root);
      _portalMessages[portal.root] =
          'The ${portal.host} catalogue could not be read.';
    } finally {
      _loadingPortals.remove(portal.root);
      notifyListeners();
    }
  }

  /// Leaf sublayers cached for [service], empty until [loadSublayers] runs.
  List<CatalogService> sublayersOf(CatalogService service) =>
      _sublayers[service.id] ?? const [];

  /// Whether sublayers for [service] are being fetched right now.
  bool isLoadingSublayers(CatalogService service) =>
      _loadingSublayers.contains(service.id);

  /// Whether sublayer metadata for [service] has already been read or failed.
  bool hasLoadedSublayers(CatalogService service) =>
      _sublayers.containsKey(service.id) ||
      _sublayerMessages.containsKey(service.id);

  /// Status note for [service]'s sublayers, such as an empty or error notice.
  String? sublayerMessage(CatalogService service) =>
      _sublayerMessages[service.id];

  /// Fetches the leaf sublayers of a `MapServer` or `FeatureServer` [service].
  Future<void> loadSublayers(CatalogService service) async {
    final catalog = layerCatalog;
    if (catalog == null ||
        service.layerId != null ||
        service.type == 'ImageServer' ||
        _sublayers.containsKey(service.id) ||
        _loadingSublayers.contains(service.id)) {
      return;
    }
    _loadingSublayers.add(service.id);
    _sublayerMessages.remove(service.id);
    notifyListeners();
    try {
      final metadata = await catalog.describe(service);
      if (_disposed) return;
      final caps = metadata['capabilities']?.toString();
      final queryable =
          service.type == 'FeatureServer' ||
          caps == null ||
          caps
              .split(',')
              .map((s) => s.trim().toLowerCase())
              .contains('query');
      final items = <CatalogService>[
        if (metadata['layers'] case final List<Object?> layers)
          for (final raw in layers)
            if (raw is Map<String, Object?>)
              if (raw['id'] case final num id)
                if (raw['subLayerIds'] == null &&
                    raw['type'] != 'Group Layer')
                  CatalogService(
                    portal: service.portal,
                    name: service.name,
                    type: service.type,
                    layerId: id.toInt(),
                    layerTitle: raw['name']?.toString(),
                    queryable: queryable,
                    themes: themesForLayer(
                      serviceName: service.name,
                      layerName: raw['name']?.toString(),
                    ),
                  ),
      ];
      _sublayers[service.id] = List.unmodifiable(items);
      if (items.isEmpty) {
        _sublayerMessages[service.id] =
            'This service lists no individual sublayers.';
      }
    } on Object {
      _sublayerMessages[service.id] = 'Sublayers could not be read.';
    } finally {
      _loadingSublayers.remove(service.id);
      notifyListeners();
    }
  }

  /// Reads all unread portals with bounded concurrency, narrowest tier first.
  Future<void> openUnreadPortals() async {
    if (layerCatalog == null || !overlaysAvailable) return;
    int tierOrder(PortalTier tier) => switch (tier) {
      PortalTier.city => 0,
      PortalTier.countyPortal => 1,
      PortalTier.partner => 2,
      PortalTier.statewide => 3,
      PortalTier.national => 4,
    };
    final pending = [
      for (final portal in portals)
        if (!_catalogue.containsKey(portal.root) &&
            !_unreadablePortals.contains(portal.root) &&
            !_loadingPortals.contains(portal.root))
          portal,
    ]..sort((a, b) => tierOrder(a.tier).compareTo(tierOrder(b.tier)));
    if (pending.isEmpty) return;
    var index = 0;
    Future<void> worker() async {
      while (index < pending.length && !_disposed) {
        final next = pending[index++];
        await openPortal(next);
      }
    }

    await Future.wait(List.generate(4, (_) => worker()));
  }

  /// Switches [service] on or off.
  ///
  /// Switching one on in offline mode does nothing; [overlaysAvailable] is
  /// what the picker disables itself on.
  void toggleOverlay(CatalogService service) {
    if (!overlaysAvailable && !isOverlayActive(service)) {
      return;
    }
    final existing = _activeOverlays.indexWhere(
      (overlay) => overlay.id == service.id,
    );
    if (existing >= 0) {
      final removed = _activeOverlays.removeAt(existing);
      if (_identifiedOverlay?.title == removed.service.title) {
        _identifiedOverlay = null;
      }
      notifyListeners();
      return;
    }
    final overlay = ActiveOverlay(
      service: service,
      color: _overlayPalette[_activeOverlays.length % _overlayPalette.length],
    );
    _activeOverlays.add(overlay);
    notifyListeners();
    unawaited(_prepareOverlay(overlay));
  }

  /// Records that [overlay]'s server failed to draw one of its tiles.
  ///
  /// A server-rendered overlay is otherwise reported as drawing the moment it
  /// is switched on, whether or not its server answers. One failed tile is
  /// not enough to say so — a busy county server drops the odd request — but
  /// [_tileErrorsBeforeFailing] of them in one view is a layer that is not
  /// drawing. The count starts again when the map moves.
  ///
  /// Called from the tile layer as images fail, which can be mid-frame, so the
  /// notification waits for the current task to finish.
  void reportOverlayTileError(ActiveOverlay overlay) {
    if (!_activeOverlays.contains(overlay) ||
        overlay.status == OverlayStatus.failed) {
      return;
    }
    overlay.tileErrors++;
    if (overlay.tileErrors < _tileErrorsBeforeFailing) {
      return;
    }
    overlay.status = OverlayStatus.failed;
    overlay.message = _tilesFailingMessage;
    scheduleMicrotask(notifyListeners);
  }

  /// Sets how strongly [overlay] draws.
  void setOverlayOpacity(ActiveOverlay overlay, double value) {
    overlay.opacity = value.clamp(0.05, 1);
    notifyListeners();
  }

  /// Moves an overlay in the draw order.
  void reorderOverlay(int from, int to) {
    if (from < 0 || from >= _activeOverlays.length) {
      return;
    }
    final overlay = _activeOverlays.removeAt(from);
    _activeOverlays.insert(to.clamp(0, _activeOverlays.length), overlay);
    notifyListeners();
  }

  /// Turns every overlay off.
  void clearOverlays() {
    if (_activeOverlays.isEmpty) {
      return;
    }
    _activeOverlays.clear();
    _identifiedOverlay = null;
    notifyListeners();
  }

  /// Resolves which endpoints an overlay draws from, then loads it.
  ///
  /// A server-rendered overlay needs nothing resolved. A queried one needs its
  /// sub-layer ids, which only the service's own metadata carries — this is
  /// the one request per service the catalogue listing deliberately skips.
  Future<void> _prepareOverlay(ActiveOverlay overlay) async {
    final catalog = layerCatalog;
    if (overlay.service.layerId != null) {
      if (overlay.isImagery) {
        overlay.status = OverlayStatus.ready;
        notifyListeners();
        if (catalog != null) {
          unawaited(_enrichImageryOverlay(overlay, catalog));
        }
        return;
      }
      overlay.featureQueries = [Uri.parse('${overlay.service.uri}/query')];
      if (catalog != null) {
        unawaited(_enrichSublayerVectorOverlay(overlay, catalog));
      }
      await _loadOverlay(overlay, _lastViewport);
      return;
    }
    if (overlay.isImagery || catalog == null) {
      overlay.status = OverlayStatus.ready;
      notifyListeners();
      if (overlay.isImagery && catalog != null) {
        unawaited(_enrichImageryOverlay(overlay, catalog));
      }
      return;
    }
    final Map<String, Object?> metadata;
    final List<int> queriedIds;
    try {
      metadata = await catalog.describe(overlay.service);
      if (_disposed || !_activeOverlays.contains(overlay)) {
        return;
      }
      overlay.extent = _extractExtent(metadata);
      final layers = metadata['layers'];
      final ids = <int>[
        if (layers is List<Object?>)
          for (final layer in layers)
            if (layer is Map<String, Object?>)
              if (layer['id'] case final num id)
                if (layer['subLayerIds'] == null) id.toInt(),
      ];
      queriedIds = ids.take(_maxQueriedSubLayers).toList(growable: false);
      overlay.featureQueries = [
        for (final id in queriedIds)
          Uri.parse('${overlay.service.uri}/$id/query'),
      ];
      overlay.droppedSubLayers = ids.length - overlay.featureQueries.length;
      if (overlay.featureQueries.isEmpty) {
        overlay.status = OverlayStatus.failed;
        overlay.message = 'This service publishes no queryable layers.';
        notifyListeners();
        return;
      }
    } on Object {
      overlay.status = OverlayStatus.failed;
      overlay.message = 'The layer description could not be read.';
      notifyListeners();
      return;
    }
    if (!_activeOverlays.contains(overlay)) {
      return;
    }
    unawaited(
      _enrichRootVectorOverlay(overlay, catalog, metadata, queriedIds),
    );
    await _loadOverlay(overlay, _lastViewport);
  }

  Future<void> _enrichImageryOverlay(
    ActiveOverlay overlay,
    LayerCatalogRepository catalog,
  ) async {
    try {
      final metadata = await catalog.describe(overlay.service);
      if (_disposed || !_activeOverlays.contains(overlay)) return;
      overlay.extent ??= _extractExtent(metadata);
    } on Object {
      // Optional enrichment: imagery already draws via service tiles.
    }
    if (_disposed || !_activeOverlays.contains(overlay)) return;
    if (overlay.service.render == OverlayRender.exportImage) {
      final legend = await _readLegendItems(catalog, overlay.service);
      if (_disposed || !_activeOverlays.contains(overlay)) return;
      if (legend.isNotEmpty) {
        overlay.legend = legend;
      }
    }
    notifyListeners();
  }

  Future<void> _enrichSublayerVectorOverlay(
    ActiveOverlay overlay,
    LayerCatalogRepository catalog,
  ) async {
    try {
      final metadata = await catalog.describe(overlay.service);
      if (_disposed || !_activeOverlays.contains(overlay)) return;
      overlay.extent ??= _extractExtent(metadata);
      final renderer = parseArcGisRenderer(metadata['drawingInfo']);
      if (renderer != null) {
        overlay.renderer = renderer;
        if (renderer.legendItems.isNotEmpty) {
          overlay.legend = renderer.legendItems;
        }
      }
    } on Object {
      // Optional enrichment: features still draw in the fallback palette color.
    }
    if (_disposed || !_activeOverlays.contains(overlay)) return;
    if (overlay.legend.isEmpty) {
      final legend = await _readLegendItems(catalog, overlay.service);
      if (_disposed || !_activeOverlays.contains(overlay)) return;
      if (legend.isNotEmpty) {
        overlay.legend = legend;
      }
    }
    notifyListeners();
  }

  Future<void> _enrichRootVectorOverlay(
    ActiveOverlay overlay,
    LayerCatalogRepository catalog,
    Map<String, Object?> rootMetadata,
    List<int> queriedIds,
  ) async {
    var renderer = parseArcGisRenderer(rootMetadata['drawingInfo']);
    CatalogService? singleChild;
    if (queriedIds.length == 1) {
      singleChild = CatalogService(
        portal: overlay.service.portal,
        name: overlay.service.name,
        type: overlay.service.type,
        layerId: queriedIds.single,
        themes: overlay.service.themes,
      );
      if (renderer == null) {
        try {
          final childMetadata = await catalog.describe(singleChild);
          if (_disposed || !_activeOverlays.contains(overlay)) return;
          overlay.extent ??= _extractExtent(childMetadata);
          renderer = parseArcGisRenderer(childMetadata['drawingInfo']);
        } on Object {
          // Optional enrichment.
        }
      }
    }
    if (_disposed || !_activeOverlays.contains(overlay)) return;
    if (renderer != null) {
      overlay.renderer = renderer;
      if (renderer.legendItems.isNotEmpty) {
        overlay.legend = renderer.legendItems;
      }
    }
    if (overlay.legend.isEmpty) {
      final legend = await _readLegendItems(
        catalog,
        singleChild ?? overlay.service,
      );
      if (_disposed || !_activeOverlays.contains(overlay)) return;
      if (legend.isNotEmpty) {
        overlay.legend = legend;
      }
    }
    notifyListeners();
  }

  Future<List<OverlayLegendItem>> _readLegendItems(
    LayerCatalogRepository catalog,
    CatalogService service,
  ) async {
    if (catalog case final LayerLegendRepository legends) {
      try {
        final raw = await legends.legend(service);
        return parseArcGisLegend(raw, layerId: service.layerId);
      } on Object {
        return const [];
      }
    }
    return const [];
  }

  static GeoBounds? _extractExtent(Map<String, Object?> metadata) =>
      parseArcGisExtent(metadata['fullExtent']) ??
      parseArcGisExtent(metadata['initialExtent']) ??
      parseArcGisExtent(metadata['extent']);

  /// Reads features for [overlay] over the current viewport.
  ///
  /// Guarded by [_viewportGeneration] for the same reason the address and
  /// parcel loads are: panning leaves several queries per overlay in flight,
  /// and without this the last to *return* wins, which is not necessarily the
  /// one for the viewport now on screen.
  Future<void> _loadOverlay(
    ActiveOverlay overlay,
    _ViewportRequest? request,
  ) async {
    if (overlay.isImagery || request == null) {
      return;
    }
    final generation = _viewportGeneration;
    overlay.status = OverlayStatus.loading;
    notifyListeners();
    try {
      final batches = await Future.wait([
        for (final query in overlay.featureQueries)
          overlayFeatures.queryViewport(query, request.bounds),
      ]);
      if (!_activeOverlays.contains(overlay) ||
          generation != _viewportGeneration) {
        return;
      }
      overlay.features = [for (final batch in batches) ...batch];
      overlay.status = overlay.features.isEmpty
          ? OverlayStatus.empty
          : OverlayStatus.ready;
      overlay.message = switch (overlay.features.length) {
        0 => 'Nothing in view. This layer may not draw at this zoom.',
        final count when count >= OverlayFeatureService.featureLimit =>
          'Showing the first $count features here. Zoom in for the rest.',
        _ => null,
      };
    } on Object catch (error) {
      if (!_activeOverlays.contains(overlay) ||
          generation != _viewportGeneration) {
        return;
      }
      overlay.status = OverlayStatus.failed;
      overlay.message = error is ArcGisException
          ? error.message
          : 'This layer could not be read.';
    } finally {
      notifyListeners();
    }
  }

  Future<void> _reloadOverlays(_ViewportRequest request) async {
    if (!overlaysAvailable) {
      return;
    }
    // A server-rendered layer is judged afresh for every view. Counted over
    // a whole session, a handful of dropped tiles scattered across an hour
    // of panning would mark a working layer failed for good; one that is
    // really broken fails again within a few tiles of the new view.
    for (final overlay in _activeOverlays) {
      if (overlay.isImagery) {
        overlay.tileErrors = 0;
        if (overlay.message == _tilesFailingMessage) {
          overlay.status = OverlayStatus.ready;
          overlay.message = null;
        }
      }
    }
    await Future.wait([
      for (final overlay in List.of(_activeOverlays))
        if (!overlay.isImagery && overlay.featureQueries.isNotEmpty)
          _loadOverlay(overlay, request),
    ]);
  }

  /// Drops notifications once disposed.
  ///
  /// Switching counties disposes this model while viewport, search, and
  /// imagery requests may still be in flight; their continuations would
  /// otherwise notify a disposed listener list.
  @override
  void notifyListeners() {
    if (_disposed) {
      return;
    }
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    routing?.dispose();
    _parcelSourceGeneration++;
    _viewportGeneration++;
    _searchGeneration++;
    _ownerLookupGeneration++;
    _areaSelectionGeneration++;
    _spotXrayGeneration++;
    _viewportSubscription.cancel();
    _searchSubscription.cancel();
    _viewportChanges.close();
    _searchChanges.close();
    super.dispose();
  }
}

@immutable
final class _ViewportRequest {
  const _ViewportRequest({required this.bounds, required this.zoom});

  final GeoBounds bounds;
  final double zoom;
}

/// Failed image tiles in one view after which a server-rendered overlay
/// reads as failed.
const _tileErrorsBeforeFailing = 4;

const _tilesFailingMessage = 'Its server is not drawing this layer here.';

/// How many sub-layers of one service an overlay will query.
///
/// A county map service can carry sixty layers; drawing all of them from one
/// switch would fire sixty viewport queries and bury the map.
const _maxQueriedSubLayers = 6;

/// Colours assigned to queried overlays in turn.
///
/// An arbitrary county layer has no meaningful colour — the app does not know
/// what `AIRPORT_INFLUENCE_AREAS` is — so overlays are told apart rather than
/// described. Server-rendered overlays ignore this and arrive with the
/// publisher's own cartography.
const _overlayPalette = <Color>[
  Color(0xFF00897B),
  Color(0xFF8E24AA),
  Color(0xFFEF6C00),
  Color(0xFF3949AB),
  Color(0xFFC2185B),
  Color(0xFF558B2F),
];

String _formatCount(int value) {
  final digits = '$value';
  return digits.replaceAllMapped(
    RegExp(r'(\d)(?=(\d{3})+$)'),
    (match) => '${match[1]},',
  );
}

/// Orders addresses the way a street list reads: by city, street, then number.
///
/// The published `fullAddress` sorts `1000 MAIN ST` above `200 MAIN ST`, which
/// is wrong in a list somebody is meant to work down.
int _byStreetOrder(Address first, Address second) {
  final city = first.city.compareTo(second.city);
  if (city != 0) {
    return city;
  }
  final street = first.streetName.compareTo(second.streetName);
  if (street != 0) {
    return street;
  }
  final number = (first.houseNumber ?? 0).compareTo(second.houseNumber ?? 0);
  if (number != 0) {
    return number;
  }
  return first.fullAddress.compareTo(second.fullAddress);
}
