part of 'gis_map_screen.dart';

class _CompactWorkspace extends StatefulWidget {
  const _CompactWorkspace({
    super.key,
    required this.viewModel,
    this.resolveAssistant,
    required this.composer,
    this.onOpenAssistantHistory,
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
    this.onOpenSettings,
    this.onOpenAbout,
  });

  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenAbout;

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

  final MapAssistant Function()? resolveAssistant;
  final AssistantComposer composer;
  final VoidCallback? onOpenAssistantHistory;
  @override
  State<_CompactWorkspace> createState() => _CompactWorkspaceState();
}

enum _PhoneSurface {
  assistant,
  property,
  results,
  layers,
  catalog,
  route,
  more,
  downloads,
  overlay,
  spotXray,
  layerDetail,
}

class _CompactWorkspaceState extends State<_CompactWorkspace> {
  _PhoneSurface? _surface;
  _PhoneSurface? _returnSurface;
  MapAssistant? _activeAssistant;
  double _fraction = .5;
  Object? _selection;
  Object? _identified;
  SpotXrayReport? _spotXray;
  bool _routeWasOpen = false;
  bool _syncPending = false;
  AreaShape? _draft;
  ActiveOverlay? _activeOverlay;
  CatalogScope? _catalogScope;
  final PageStorageBucket _storage = PageStorageBucket();
  GisMapViewModel get model => widget.viewModel;

  @override
  void initState() {
    super.initState();
    model.addListener(_sync);
    model.routing?.addListener(_sync);
    _sync();
  }

  @override
  void didUpdateWidget(_CompactWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewModel, widget.viewModel)) {
      oldWidget.viewModel.removeListener(_sync);
      oldWidget.viewModel.routing?.removeListener(_sync);
      widget.viewModel.addListener(_sync);
      widget.viewModel.routing?.addListener(_sync);
      _selection = null;
      _identified = null;
      _spotXray = null;
      _routeWasOpen = false;
      _sync();
    }
  }

  @override
  void dispose() {
    model.removeListener(_sync);
    model.routing?.removeListener(_sync);
    super.dispose();
  }

  void _sync() {
    if (_syncPending) return;
    _syncPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncPending = false;
      if (!mounted) return;
      setState(() {
        final selection = model.selectedParcel ?? model.selectedAddress;
        if (selection != _selection) {
          _selection = selection;
          if (selection != null) {
            _surface = _PhoneSurface.property;
            _fraction = .4;
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _revealSelection(),
            );
          } else if (_surface == _PhoneSurface.property) {
            _surface = null;
          }
        }
        if (model.identifiedOverlay != _identified) {
          _identified = model.identifiedOverlay;
          if (_identified != null) {
            _surface = _PhoneSurface.overlay;
            _fraction = .5;
          } else if (_surface == _PhoneSurface.overlay) {
            _surface = null;
          }
        }
        if (model.spotXrayReport != _spotXray) {
          final previous = _spotXray;
          final current = model.spotXrayReport;
          _spotXray = current;
          final startedNewInspection =
              current != null &&
              (previous == null ||
                  previous.point != current.point ||
                  (current.status == SpotXrayStatus.loading &&
                      previous.status != SpotXrayStatus.loading &&
                      current.sourcesChecked == 0 &&
                      current.hits.isEmpty &&
                      current.failedRequests == 0));
          if (startedNewInspection) {
            _surface = _PhoneSurface.spotXray;
            _fraction = .5;
          } else if (current == null && _surface == _PhoneSurface.spotXray) {
            _surface = null;
          }
        }
        final routeOpen = model.routing?.panelOpen ?? false;
        if (routeOpen && !_routeWasOpen) {
          _surface = _PhoneSurface.route;
          _fraction = .5;
        } else if (!routeOpen && _surface == _PhoneSurface.route) {
          _surface = null;
        }
        _routeWasOpen = routeOpen;
      });
    });
  }

  void _show(_PhoneSurface surface, {double fraction = .5}) {
    FocusManager.instance.primaryFocus?.unfocus();
    if (surface != _PhoneSurface.route) model.routing?.showPanel(false);
    model.setAreaSelectMode(false);
    model.setSpotXrayMode(false);
    setState(() {
      _draft = null;
      _returnSurface = null;
      _surface = surface;
      _fraction = fraction;
    });
  }

  void _openAssistant() {
    final resolve = widget.resolveAssistant;
    if (resolve == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    model.routing?.showPanel(false);
    model.setAreaSelectMode(false);
    model.setSpotXrayMode(false);
    final previous = _surface != null && _surface != _PhoneSurface.assistant
        ? _surface
        : _returnSurface;
    setState(() {
      _draft = null;
      _returnSurface = previous;
      _activeAssistant ??= resolve();
      _surface = _PhoneSurface.assistant;
      _fraction = MediaQuery.sizeOf(context).height < 500 ? .72 : .56;
    });
  }

  void _close() {
    if (_surface == _PhoneSurface.route) model.routing?.showPanel(false);
    if (_surface == _PhoneSurface.spotXray) model.clearSpotXray();
    if (_surface == _PhoneSurface.assistant && _returnSurface != null) {
      final backTo = _returnSurface!;
      setState(() {
        _surface = backTo;
        _returnSurface = null;
        _fraction = backTo == _PhoneSurface.property ? .4 : .5;
      });
    } else {
      setState(() {
        _surface = null;
        _returnSurface = null;
      });
    }
    FocusManager.instance.primaryFocus?.unfocus();
  }

  double get _textGrowth =>
      (MediaQuery.textScalerOf(context).scale(1) - 1).clamp(0, 1).toDouble();
  double get _barHeight => 68.0 + _textGrowth * 18;
  double get _headerHeight => 60.0 + _textGrowth * 20;

  void _revealSelection() {
    if (!mounted || _fraction > .8) return;
    final camera = widget.mapController.camera;
    final point =
        model.selectedAddress?.position ??
        (model.selectedParcel == null
            ? null
            : LatLng(
                (model.selectedParcel!.bounds.north +
                        model.selectedParcel!.bounds.south) /
                    2,
                (model.selectedParcel!.bounds.east +
                        model.selectedParcel!.bounds.west) /
                    2,
              ));
    if (point == null) return;
    final size = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final sheet = (size.height - safe.vertical - _barHeight - 12) * _fraction;
    // Centre the property in the map left visible between header and sheet.
    widget.mapController.move(
      point,
      camera.zoom,
      offset: Offset(
        0,
        (safe.top + _headerHeight - safe.bottom - _barHeight - sheet) / 2,
      ),
    );
  }

  Future<void> _search() async {
    await Navigator.of(context).push<void>(
      WorkspaceLayout.route(
        context,
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Search addresses')),
          body: SafeArea(
            child: ListenableBuilder(
              listenable: model,
              builder: (context, _) => Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: _SearchField(
                      controller: widget.searchController,
                      focusNode: widget.searchFocus,
                      viewModel: model,
                      onSubmitted: (query) {
                        _submitTopSearchResult(
                          query: query,
                          places: model.placeResults,
                          addresses: model.searchResults,
                          onAddressSelected: (address) {
                            widget.onAddressSelected(address);
                            Navigator.of(context).pop();
                          },
                          onPlaceSelected: (place) {
                            Navigator.of(context).pop();
                            widget.onPlaceSelected(place);
                          },
                        );
                      },
                    ),
                  ),
                  Expanded(
                    child: model.searchResults.isEmpty && model.placeResults.isEmpty
                        ? Center(
                            child: Text(
                              model.isSearching
                                  ? 'Searching…'
                                  : 'Search for an address, city, county or coordinates.',
                              textAlign: TextAlign.center,
                            ),
                          )
                        : _SearchResults(
                            query: widget.searchController.text,
                            results: model.searchResults,
                            places: model.placeResults,
                            stateCode: model.stateCode,
                            onSelected: (address) {
                              widget.onAddressSelected(address);
                              Navigator.of(context).pop();
                            },
                            onPlaceSelected: (place) {
                              Navigator.of(context).pop();
                              widget.onPlaceSelected(place);
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    widget.searchFocus.unfocus();
  }

  void _openSearch() {
    _search();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => widget.searchFocus.requestFocus(),
    );
  }

  void _startDrawing() {
    _close();
    setState(() => _draft = null);
    model.setAreaSelectMode(true);
  }

  void _startSpotXray() {
    _close();
    setState(() => _draft = null);
    model.setSpotXrayMode(true);
  }

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final bottomChrome = keyboard > 0 ? keyboard : safe.bottom + _barHeight;
    final drawing = model.areaSelectMode || _draft != null;
    final picking = model.routing?.pickingStop != null;
    final barHeight = _barHeight;
    final headerHeight = _headerHeight;
    return PopScope(
      canPop: _surface == null && !drawing && !model.spotXrayMode,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (drawing) {
          setState(() => _draft = null);
          model.setAreaSelectMode(false);
        } else if (model.spotXrayMode) {
          model.setSpotXrayMode(false);
        } else {
          _close();
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final maxSheet = math.max(
              0.0,
              constraints.maxHeight - safe.top - bottomChrome - 12,
            );
            final showSheet = _surface != null && !drawing && !picking;
            final height = showSheet
                ? (maxSheet * (keyboard > 0 ? 1 : _fraction))
                      .clamp(math.min(170.0, maxSheet), maxSheet)
                      .toDouble()
                : 0.0;
            final expanded = showSheet && height > maxSheet * .8;
            final padding = EdgeInsets.fromLTRB(
              safe.left,
              safe.top + headerHeight,
              safe.right,
              bottomChrome + height,
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: _MapSurface(
                    viewModel: model,
                    mapController: widget.mapController,
                    initialCenter: widget.initialCenter,
                    initialBounds: widget.initialBounds,
                    countySelection: widget.countySelection,
                    hierarchy: widget.hierarchy,
                    onViewportChanged: widget.onViewportChanged,
                    onSelectCrumb: widget.onSelectCrumb,
                    onSelectCity: widget.onSelectCity,
                    enableBaseMap: widget.enableBaseMap,
                    compact: true,
                    overlayPadding: padding,
                    draftArea: _draft,
                    onDraftChanged: (shape) => setState(() => _draft = shape),
                    onDrawn: (shape) {
                      setState(() => _draft = shape);
                      model.setAreaSelectMode(false);
                    },
                    onOpenAreaResults: () => _show(_PhoneSurface.results),
                  ),
                ),
                if (!drawing && !picking && !expanded)
                  Positioned(
                    top: safe.top + 8,
                    left: safe.left + 12,
                    right: safe.right + 12,
                    child: Material(
                      key: const Key('phone-header'),
                      elevation: 3,
                      borderRadius: BorderRadius.circular(20),
                      child: Row(
                        children: [
                          IconButton(
                            key: const Key('open-phone-search'),
                            tooltip: 'Search addresses',
                            onPressed: _openSearch,
                            icon: const Icon(Icons.search),
                          ),
                          Expanded(
                            child: widget.countySelection == null
                                ? Text(
                                    model.countyName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  )
                                : CountyMenuButton(
                                    selection: widget.countySelection!,
                                    enabled: !model.snapshotStatus.isImporting,
                                  ),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ),
                    ),
                  ),
                if (showSheet)
                  Positioned(
                    left: safe.left,
                    right: safe.right,
                    bottom: bottomChrome,
                    child: CompactSheet(
                      title: _title,
                      height: height,
                      maximumHeight: maxSheet,
                      onHeightChanged: (value) =>
                          setState(() => _fraction = value / maxSheet),
                      onClose: _close,
                      closeButtonKey: _surface == _PhoneSurface.assistant
                          ? const Key('assistant-map-button')
                          : null,
                      actions: _surface == _PhoneSurface.assistant &&
                              widget.onOpenAssistantHistory != null
                          ? [
                              IconButton(
                                key: const Key('assistant-history-button'),
                                tooltip: 'Conversation history',
                                onPressed: widget.onOpenAssistantHistory,
                                icon: const Icon(Icons.history),
                              ),
                            ]
                          : const [],
                      onSettled: () =>
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted) return;
                            if (_surface == _PhoneSurface.property) {
                              _revealSelection();
                            }
                            if (_surface == _PhoneSurface.route) {
                              model.routing?.fit();
                            }
                          }),
                      onBack:
                          (_surface == _PhoneSurface.catalog ||
                              _surface == _PhoneSurface.layerDetail)
                          ? () => _show(_PhoneSurface.layers)
                          : null,
                      child: PageStorage(bucket: _storage, child: _content()),
                    ),
                  ),
                if (!drawing && !picking && keyboard == 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Material(
                      elevation: 8,
                      color: Theme.of(context).colorScheme.surface,
                      child: SafeArea(
                        top: false,
                        child: SizedBox(
                          height: barHeight,
                          child: Row(
                            children: [
                              if (widget.resolveAssistant != null)
                                _action(
                                  'Ask AI',
                                  Icons.auto_awesome_outlined,
                                  _openAssistant,
                                  'open-assistant-button',
                                ),
                              _action(
                                'Layers',
                                Icons.layers_outlined,
                                () => _show(_PhoneSurface.layers),
                                'open-phone-layers',
                              ),
                              if (model.routing != null)
                                _action(
                                  'Route',
                                  Icons.route,
                                  () {
                                    _show(_PhoneSurface.route);
                                    model.routing!.showPanel(true);
                                  },
                                  'open-route-builder',
                                ),
                              _action(
                                'More',
                                Icons.more_horiz,
                                () => _show(_PhoneSurface.more),
                                'open-map-tools',
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (picking)
                  Positioned(
                    left: safe.left + 12,
                    right: safe.right + 12,
                    bottom: safe.bottom + 12,
                    child: Material(
                      borderRadius: BorderRadius.circular(16),
                      elevation: 4,
                      child: ListTile(
                        title: Text(
                          'Tap the map for stop ${model.routing!.pickingStop! + 1}',
                        ),
                        trailing: TextButton(
                          onPressed: () => model.routing!.showPanel(true),
                          child: const Text('Cancel'),
                        ),
                      ),
                    ),
                  ),
                if (_draft != null)
                  Positioned(
                    left: safe.left + 12,
                    right: safe.right + 12,
                    bottom: safe.bottom + 12,
                    child: Material(
                      elevation: 4,
                      borderRadius: BorderRadius.circular(16),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            const Text('Adjust the area handles'),
                            TextButton(
                              key: const Key('cancel-area-draft-button'),
                              onPressed: () => setState(() => _draft = null),
                              child: const Text('Cancel'),
                            ),
                            FilledButton(
                              key: const Key('confirm-area-draft-button'),
                              onPressed: () {
                                final shape = _draft!;
                                setState(() {
                                  _draft = null;
                                  _surface = _PhoneSurface.results;
                                  _fraction = .5;
                                });
                                model.selectArea(shape);
                              },
                              child: const Text('Done'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _action(
    String title,
    IconData icon,
    VoidCallback? action,
    String key,
  ) => Expanded(
    child: TextButton(
      key: Key(key),
      onPressed: action,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        minimumSize: const Size(48, 56),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon),
          const SizedBox(height: 2),
          Text(
            title,
            maxLines: 1,
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ],
      ),
    ),
  );

  String get _title => switch (_surface) {
    _PhoneSurface.assistant => 'Ask AI',
    _PhoneSurface.property => 'Property',
    _PhoneSurface.results => 'Area results',
    _PhoneSurface.layerDetail => 'Layer details',
    _PhoneSurface.layers => 'Layers & imagery',
    _PhoneSurface.catalog => 'Published layers',
    _PhoneSurface.route => 'Route',
    _PhoneSurface.more => 'Map tools',
    _PhoneSurface.downloads => 'Offline downloads',
    _PhoneSurface.overlay => 'Map feature',
    _PhoneSurface.spotXray => 'What covers this spot',
    null => '',
  };

  Widget _content() => switch (_surface) {
    _PhoneSurface.assistant => AssistantPanel(
      assistant: _activeAssistant!,
      composer: widget.composer,
      compact: true,
      embeddedInSheet: true,
      onOpenHistory: widget.onOpenAssistantHistory,
      contextLabel:
          model.selectedAddress?.fullAddress ??
          model.selectedParcel?.situsAddress ??
          (model.areaSelection != null
              ? '${model.countyName} · Drawn area'
              : '${model.countyName} · Map view'),
      onClose: _close,
    ),
    _PhoneSurface.property => ListView(
      key: const PageStorageKey('property'),
      padding: const EdgeInsets.all(8),
      children: [
        _SelectionCard(
          viewModel: model,
          onWebSearch: widget.onWebSearch,
          compact: true,
          onAssistant: widget.resolveAssistant == null ? null : _openAssistant,
        ),
      ],
    ),
    _PhoneSurface.results =>
      model.areaSelection == null
          ? const Center(child: Text('Draw an area to see its addresses.'))
          : AreaResultsPanel(
              viewModel: model,
              selection: model.areaSelection!,
              onAddressSelected: widget.onAddressSelected,
            ),
    _PhoneSurface.layerDetail => _layerDetails(),
    _PhoneSurface.layers => _layers(),
    _PhoneSurface.catalog => LayerCatalogSheet(
      viewModel: model,
      compact: true,
      initialScope: _catalogScope,
      onZoomToOverlay: (overlay) {
        _zoomToOverlay(widget.mapController, overlay);
        _close();
      },
    ),
    _PhoneSurface.route => RouteBuilderPanel(
      model: model.routing!,
      near: () => widget.mapController.camera.center,
    ),
    _PhoneSurface.more => ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        if (model.selectedAddress != null || model.selectedParcel != null)
          ListTile(
            leading: const Icon(Icons.home_work_outlined),
            title: const Text('Selected property'),
            onTap: () => _show(_PhoneSurface.property),
          ),
        ListTile(
          leading: const Icon(Icons.draw_outlined),
          title: const Text('Draw an area'),
          onTap: _startDrawing,
        ),
        if (model.spotXrayAvailable)
          ListTile(
            key: const Key('start-spot-xray'),
            leading: const Icon(Icons.radar),
            title: const Text('Inspect a spot'),
            onTap: _startSpotXray,
          ),
        ListTile(
          leading: const Icon(Icons.download_outlined),
          title: const Text('Offline downloads'),
          onTap: () => _show(_PhoneSurface.downloads),
        ),
        if (model.areaSelection != null)
          ListTile(
            leading: const Icon(Icons.list),
            title: const Text('Area results'),
            onTap: () => _show(_PhoneSurface.results),
          ),
        if (widget.onOpenSettings != null || widget.onOpenAbout != null) ...[
          const Divider(),
          if (widget.onOpenSettings != null)
            ListTile(
              key: const Key('phone-open-settings'),
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Settings'),
              onTap: () {
                _close();
                widget.onOpenSettings?.call();
              },
            ),
          if (widget.onOpenAbout != null)
            ListTile(
              key: const Key('phone-open-about'),
              leading: const Icon(Icons.info_outline),
              title: const Text('About Atlas'),
              onTap: () {
                _close();
                widget.onOpenAbout?.call();
              },
            ),
        ],
      ],
    ),
    _PhoneSurface.downloads => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _CoverageNotice(
          message:
              'Download the visible area or the county for offline parcel and address access. Basemap tiles and online layers are not included.',
        ),
        _SnapshotCard(viewModel: model),
        SegmentedButton<DataMode>(
          segments: const [
            ButtonSegment(value: DataMode.live, label: Text('Live')),
            ButtonSegment(value: DataMode.offline, label: Text('Offline')),
          ],
          selected: {model.mode},
          onSelectionChanged: (values) => model.setMode(values.first),
        ),
      ],
    ),
    _PhoneSurface.overlay =>
      model.identifiedOverlay == null
          ? const SizedBox.shrink()
          : OverlayFeatureInspector(
              identified: model.identifiedOverlay!,
              onClose: () {
                model.clearIdentifiedOverlay();
                _close();
              },
            ),
    _PhoneSurface.spotXray =>
      model.spotXrayReport == null
          ? const SizedBox.shrink()
          : SpotXrayPanel(
              viewModel: model,
              report: model.spotXrayReport!,
              compact: true,
              onClose: () {
                model.clearSpotXray();
                _close();
              },
            ),
    null => const SizedBox.shrink(),
  };

  Widget _layerDetails() {
    // Read the live entry: opacity changes replace the overlay object.
    final chosen = _activeOverlay;
    final overlay =
        model.activeOverlays.where((o) => o.id == chosen?.id).firstOrNull ??
        chosen;
    if (overlay == null) {
      return const Center(child: Text('Choose a layer to see its details.'));
    }
    final isActive = model.isOverlayActive(overlay.service);
    final modelIndex = model.activeOverlays.indexOf(overlay);
    final legendItems = overlay.namedLegendItems;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          overlay.service.title,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        SwitchListTile(
          title: const Text('Show on map'),
          value: isActive,
          onChanged: (_) => model.toggleOverlay(overlay.service),
        ),
        Text('Opacity: ${(overlay.opacity * 100).round()}%'),
        Slider(
          value: overlay.opacity,
          label: '${(overlay.opacity * 100).round()}%',
          onChanged: isActive
              ? (value) => model.setOverlayOpacity(overlay, value)
              : null,
        ),
        if (isActive) OverlayStatusLine(overlay: overlay),
        if (overlay.usableExtent != null ||
            (isActive && model.activeOverlays.length > 1)) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (overlay.usableExtent != null)
                OutlinedButton.icon(
                  onPressed: () {
                    _zoomToOverlay(widget.mapController, overlay);
                    _close();
                  },
                  icon: const Icon(Icons.center_focus_weak, size: 18),
                  label: const Text('Zoom to layer'),
                ),
              if (isActive && modelIndex >= 0 && model.activeOverlays.length > 1) ...[
                OutlinedButton.icon(
                  onPressed: modelIndex < model.activeOverlays.length - 1
                      ? () => model.reorderOverlay(modelIndex, modelIndex + 1)
                      : null,
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  label: const Text('Draw above'),
                ),
                OutlinedButton.icon(
                  onPressed: modelIndex > 0
                      ? () => model.reorderOverlay(modelIndex, modelIndex - 1)
                      : null,
                  icon: const Icon(Icons.arrow_downward, size: 18),
                  label: const Text('Draw below'),
                ),
              ],
            ],
          ),
        ],
        if (legendItems.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('Legend', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          OverlayLegendList(
            items: legendItems,
            maxItems: 30,
            expandable: true,
          ),
        ],
        const SizedBox(height: 16),
        const Text('Source'),
        SelectableText(overlay.service.uri.toString()),
        TextButton.icon(
          onPressed: () {
            final uri = overlay.service.uri;
            widget.onWebSearch(
              uri.scheme == 'https'
                  ? uri
                  : googleResearchUri(uri.toString()),
            );
          },
          icon: const Icon(Icons.travel_explore),
          label: const Text('Research source'),
        ),
      ],
    );
  }

  Widget _layers() {
    final theme = Theme.of(context);
    final quickLayers = [
      (
        key: const Key('quick-parcel-chip'),
        icon: Icons.grid_4x4_outlined,
        label: 'Parcels',
        selected: model.parcelsVisible,
        onSelected: model.parcelsAvailable
            ? (bool enabled) =>
                  _toggleParcelLayer(model, widget.mapController, enabled)
            : null,
      ),
      (
        key: const Key('quick-address-chip'),
        icon: Icons.location_on_outlined,
        label: 'Addresses',
        selected: model.addressesVisible,
        onSelected: model.parcelsAvailable ? model.setAddressesVisible : null,
      ),
      (
        key: const Key('quick-alpr-chip'),
        icon: Icons.videocam_outlined,
        label: 'ALPR',
        selected: model.alprCamerasVisible,
        onSelected: model.alprCamerasAvailable
            ? model.setAlprCamerasVisible
            : null,
      ),
      (
        key: const Key('quick-boundary-chip'),
        icon: Icons.polyline_outlined,
        label: 'Boundary',
        selected: model.boundaryVisible,
        onSelected: model.setBoundaryVisible,
      ),
    ];
    return ListView(
      key: const PageStorageKey('phone-layers'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Row(
            children: [
              for (final item in quickLayers)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    key: item.key,
                    selected: item.selected,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    avatar: Icon(item.icon, size: 16),
                    label: Text(item.label),
                    onSelected: item.onSelected,
                  ),
                ),
            ],
          ),
        ),
        if (model.activeOverlays.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
            child: Text(
              'Active layers',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          for (final overlay in model.activeOverlays.reversed)
            ListTile(
              key: ValueKey('active-layer-${overlay.id}'),
              dense: true,
              visualDensity: VisualDensity.compact,
              leading: OverlayLegendSwatch.forOverlay(overlay, size: 18),
              title: Text(overlay.service.title),
              subtitle: OverlayStatusLine(overlay: overlay),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: ValueKey('hide-active-layer-${overlay.id}'),
                    tooltip: 'Hide layer',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.visibility_off_outlined, size: 18),
                    onPressed: () => model.toggleOverlay(overlay.service),
                  ),
                  const Icon(Icons.chevron_right, size: 18),
                ],
              ),
              onTap: () {
                _activeOverlay = overlay;
                _show(_PhoneSurface.layerDetail);
              },
            ),
          const Divider(height: 8),
        ],
        if (model.scanSources != null || model.loadEducation != null)
          ViewDiscoveryPanel(
            key: ObjectKey(model),
            model: model,
            zoomHere: () {
              final camera = widget.mapController.camera;
              widget.mapController.move(
                camera.center,
                math.max(10.0, camera.zoom),
              );
              _close();
            },
            showPlace: (point) {
              widget.mapController.move(point, 14);
              _close();
            },
          ),
        if (model.coverageMessage case final message?)
          _CoverageNotice(message: message),
        _LayerSwitch(
          key: const Key('address-layer-switch'),
          icon: Icons.location_on_outlined,
          title: 'Addresses',
          subtitle: 'Address points',
          value: model.addressesVisible,
          onChanged: model.parcelsAvailable ? model.setAddressesVisible : null,
        ),
        _ParcelLayerSwitch(
          viewModel: model,
          mapController: widget.mapController,
          title: 'Parcels',
        ),
        _LayerSwitch(
          key: const Key('alpr-layer-switch'),
          icon: Icons.videocam_outlined,
          title: 'License-plate readers',
          subtitle: 'Flock and other ALPRs',
          value: model.alprCamerasVisible,
          onChanged: model.alprCamerasAvailable
              ? model.setAlprCamerasVisible
              : null,
        ),
        _LayerSwitch(
          key: const Key('boundary-layer-switch'),
          icon: Icons.polyline_outlined,
          title: 'County boundary',
          subtitle: model.countyName,
          value: model.boundaryVisible,
          onChanged: model.setBoundaryVisible,
        ),
        ListTile(
          key: const Key('open-layer-catalog'),
          leading: const Icon(Icons.travel_explore),
          title: const Text('Browse published layers'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            _catalogScope = null;
            _show(_PhoneSurface.catalog);
          },
        ),
        if (model.overlaysAvailable && model.portalGroups.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: JurisdictionStackStrip(
              viewModel: model,
              onSelectScope: (scope) {
                _catalogScope = scope;
                _show(_PhoneSurface.catalog);
              },
            ),
          ),
        if (model.imageryAvailable) _ImageryCard(viewModel: model),
      ],
    );
  }
}
