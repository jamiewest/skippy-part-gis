import 'package:flutter/material.dart';
import 'package:riverside_atlas/data/services/layer_themes.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/ui/features/map/view_models/active_overlay.dart';
import 'package:riverside_atlas/ui/features/map/view_models/gis_map_view_model.dart';
import 'package:riverside_atlas/ui/features/map/widgets/active_layers_card.dart';

export 'package:riverside_atlas/ui/features/map/widgets/active_layers_card.dart'
    show OverlayStatusLine;

/// Browsable list of everything a county's public catalogues publish.
///
/// The counties publish tens of thousands of services and a raw list is
/// unusable — San Bernardino's own catalogue puts `HomelessContactForm` beside
/// its parcels. Entries are therefore filtered to what can be drawn, grouped
/// by theme, and searchable, because any ranking will bury something somebody
/// wants.
///
/// Sources are listed by publisher, not by server. A publisher's catalogues
/// are read together and merged, and each layer names the server it came
/// from, so one county never appears as several identically named sources.
class LayerCatalogSheet extends StatefulWidget {
  /// Creates the catalogue browser for [viewModel].
  const LayerCatalogSheet({
    required this.viewModel,
    this.compact = false,
    this.onClose,
    this.initialScope,
    this.onZoomToOverlay,
    super.key,
  });

  /// The workspace whose county catalogues are listed.
  final GisMapViewModel viewModel;

  /// Embedded in the phone's workspace sheet, which supplies its own title,
  /// close control and active-layer list.
  final bool compact;

  /// Closes the browser when it is hosted beside the map rather than pushed
  /// over it. Null pops the route the sheet was pushed in.
  final VoidCallback? onClose;

  /// Optional jurisdiction scope to open directly, such as [CatalogScope.city]
  /// or [CatalogScope.state].
  final CatalogScope? initialScope;

  /// Optional callback to frame an active overlay's extent on the map.
  final ValueChanged<ActiveOverlay>? onZoomToOverlay;

  @override
  State<LayerCatalogSheet> createState() => _LayerCatalogSheetState();
}

/// How wide an area a source covers, which is how the picker is divided.
enum CatalogScope {
  city('City'),
  local('Local'),
  state('State'),
  national('Federal');

  const CatalogScope(this.label);

  final String label;

  static CatalogScope of(PortalGroup group) => switch (group.tier) {
    PortalTier.city => CatalogScope.city,
    PortalTier.countyPortal || PortalTier.partner => CatalogScope.local,
    PortalTier.statewide => CatalogScope.state,
    PortalTier.national => CatalogScope.national,
  };
}

class _LayerCatalogSheetState extends State<LayerCatalogSheet> {
  final TextEditingController _search = TextEditingController();
  late CatalogScope? _scope = widget.initialScope;
  CatalogScope? _searchFilterScope;
  String? _groupKey;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(LayerCatalogSheet old) {
    super.didUpdateWidget(old);
    // A county switch replaces the view model under a sheet hosted in the
    // pane. The old county's choice means nothing in the new one.
    if (!identical(old.viewModel, widget.viewModel)) {
      _scope = widget.initialScope;
      _groupKey = null;
      _searchFilterScope = null;
      _start();
    } else if (widget.initialScope != old.initialScope &&
        widget.initialScope != null) {
      _scope = widget.initialScope;
      _groupKey = null;
    }
  }

  /// Asks what publishes here, once the current frame is done.
  ///
  /// Reading a catalogue notifies the view model's listeners, and this runs
  /// while the sheet is still mounting. The map screen's listeners are
  /// already built and are not descendants of this sheet, so notifying now
  /// is a build-during-build. Opening the panel is also what asks whether
  /// anything else publishes here: it is dozens of requests and the map does
  /// not need the answer until somebody looks at the list.
  void _start() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        widget.viewModel.discoverPortals();
      }
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _select(PortalGroup group) {
    setState(() {
      _scope = CatalogScope.of(group);
      _groupKey = group.key;
    });
    widget.viewModel.openGroup(group);
  }

  void _selectScope(CatalogScope scope, List<PortalGroup> groups) {
    final first = groups.where((group) => CatalogScope.of(group) == scope);
    if (first.firstOrNull case final group?) {
      _select(group);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.viewModel,
      builder: (context, _) {
        final viewModel = widget.viewModel;
        final groups = viewModel.portalGroups;
        final header = _SheetHeader(
          viewModel: viewModel,
          showTitle: !widget.compact,
          onClose: widget.onClose,
          search: _search,
          onSearch: (_) => setState(() {}),
          onSubmitted: (_) => viewModel.openUnreadPortals(),
        );
        if (groups.isEmpty) {
          return Column(
            children: [
              if (!widget.compact) header,
              Expanded(
                child: _Empty(
                  message:
                      viewModel.discoveryStatus ==
                          PortalDiscoveryStatus.searching
                      ? 'Looking for catalogues published over '
                            '${viewModel.countyName}…'
                      : 'No public map catalogue was found for '
                            '${viewModel.countyName}.',
                ),
              ),
            ],
          );
        }
        final scopes = [
          for (final scope in CatalogScope.values)
            if (groups.any((group) => CatalogScope.of(group) == scope)) scope,
        ];
        final scope = scopes.contains(_scope) ? _scope! : scopes.first;
        final inScope = [
          for (final group in groups)
            if (CatalogScope.of(group) == scope) group,
        ];
        final group =
            inScope.where((group) => group.key == _groupKey).firstOrNull ??
            inScope.first;
        // The selected source can change without a tap — the first one is
        // chosen for the user, and live search can add a server to a
        // publisher already listed. Either way it has to be read to be shown.
        if (!viewModel.isGroupRead(group) && !viewModel.isLoadingGroup(group)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              viewModel.openGroup(group);
            }
          });
        }
        final query = _search.text.trim().toLowerCase();
        // The title and search stay put, and the source picker gets at most
        // a third of the height. Scrolled together, as they once were, the
        // description and search field pushed the sources out of sight — the
        // one thing somebody opening this panel has come to choose.
        return LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              // A search spans every source, so while there is one the
              // picker would only take room from the results.
              if (query.isEmpty) ...[
                if (scopes.length > 1)
                  _ScopeSelector(
                    scopes: scopes,
                    active: scope,
                    counts: {
                      for (final scope in scopes)
                        scope: groups
                            .where((group) => CatalogScope.of(group) == scope)
                            .length,
                    },
                    onSelected: (scope) => _selectScope(scope, groups),
                  ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight.isFinite
                        ? constraints.maxHeight / 3
                        : 160,
                  ),
                  child: SingleChildScrollView(
                    child: _SourceChips(
                      viewModel: viewModel,
                      groups: inScope,
                      active: group,
                      onSelected: _select,
                    ),
                  ),
                ),
                _SourceDetails(group: group),
              ],
              _DiscoveryNote(status: viewModel.discoveryStatus),
              const Divider(height: 1),
              Expanded(
                child: query.isEmpty
                    ? _GroupBody(viewModel: viewModel, group: group)
                    : _SearchBody(
                        viewModel: viewModel,
                        groups: groups,
                        query: query,
                        filterScope: _searchFilterScope,
                        onFilterScope: (scope) =>
                            setState(() => _searchFilterScope = scope),
                      ),
              ),
              if (!widget.compact && viewModel.activeOverlays.isNotEmpty)
                _ActiveOverlayBar(
                  viewModel: viewModel,
                  theme: theme,
                  onZoomToOverlay: widget.onZoomToOverlay,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Interactive pills showing each active jurisdiction tier covering the map.
class JurisdictionStackStrip extends StatelessWidget {
  /// Creates a jurisdiction stack strip for [viewModel].
  const JurisdictionStackStrip({
    required this.viewModel,
    required this.onSelectScope,
    super.key,
  });

  final GisMapViewModel viewModel;
  final ValueChanged<CatalogScope> onSelectScope;

  @override
  Widget build(BuildContext context) {
    final groups = viewModel.portalGroups;
    if (!viewModel.overlaysAvailable || groups.isEmpty) {
      return const SizedBox.shrink();
    }
    final byScope = <CatalogScope, List<PortalGroup>>{};
    for (final group in groups) {
      byScope.putIfAbsent(CatalogScope.of(group), () => []).add(group);
    }
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final scope in CatalogScope.values)
          if (byScope[scope] case final inScope? when inScope.isNotEmpty)
            ActionChip(
              key: ValueKey('jurisdiction-chip-${scope.name}'),
              visualDensity: VisualDensity.compact,
              avatar: Icon(_scopeIcon(scope), size: 16),
              label: Text(_scopeChipLabel(scope, inScope)),
              onPressed: () => onSelectScope(scope),
            ),
      ],
    );
  }

  static String _scopeChipLabel(
    CatalogScope scope,
    List<PortalGroup> inScope,
  ) => switch (scope) {
    CatalogScope.city =>
      inScope.length == 1
          ? 'City · ${inScope.single.publisher}'
          : 'Cities · ${inScope.length}',
    CatalogScope.local => 'County & local · ${inScope.length}',
    CatalogScope.state => 'State · ${inScope.length}',
    CatalogScope.national => 'Federal · ${inScope.length}',
  };

  static IconData _scopeIcon(CatalogScope scope) => switch (scope) {
    CatalogScope.city => Icons.location_city,
    CatalogScope.local => Icons.account_balance,
    CatalogScope.state => Icons.map_outlined,
    CatalogScope.national => Icons.public,
  };
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.viewModel,
    required this.search,
    required this.onSearch,
    required this.onSubmitted,
    this.onClose,
    this.showTitle = true,
  });

  final GisMapViewModel viewModel;
  final bool showTitle;
  final VoidCallback? onClose;
  final TextEditingController search;
  final ValueChanged<String> onSearch;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showTitle)
            Row(
              children: [
                // Hosted beside the map, the browser is a page within the
                // pane, and the way out of it is back to the pane's tools.
                if (onClose case final close?)
                  IconButton(
                    key: const Key('close-layer-catalog'),
                    onPressed: close,
                    icon: const Icon(Icons.arrow_back),
                    tooltip: 'Back',
                  ),
                Expanded(
                  child: Text(
                    'Published layers',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (onClose == null)
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close),
                    tooltip: 'Close',
                  ),
              ],
            ),
          // Live is the normal case and needs no paragraph; each source
          // names its own publisher and tier below. Offline is the case that
          // changes what the panel can do, so only that is spelled out.
          if (!viewModel.overlaysAvailable)
            Text(
              'Unavailable offline. These layers are read live from their '
              'publishers and are not stored in a snapshot.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextField(
              controller: search,
              textInputAction: TextInputAction.search,
              onChanged: onSearch,
              onSubmitted: onSubmitted,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search layers from every source',
                isDense: true,
                border: const OutlineInputBorder(),
                suffixIcon: search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          search.clear();
                          onSearch('');
                        },
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// City, local, state or federal: the first cut through dozens of sources.
///
/// A single strip of every publisher had to be scrolled sideways to find
/// anything, and the county's own catalogue sat beside CAL FIRE and FEMA.
class _ScopeSelector extends StatelessWidget {
  const _ScopeSelector({
    required this.scopes,
    required this.active,
    required this.counts,
    required this.onSelected,
  });

  final List<CatalogScope> scopes;
  final CatalogScope active;
  final Map<CatalogScope, int> counts;
  final ValueChanged<CatalogScope> onSelected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<CatalogScope>(
          key: const Key('catalog-scope'),
          showSelectedIcon: false,
          segments: [
            for (final scope in scopes)
              ButtonSegment(
                value: scope,
                label: Text('${scope.label} (${counts[scope]})'),
              ),
          ],
          selected: {active},
          onSelectionChanged: (values) => onSelected(values.first),
        ),
      ),
    );
  }
}

class _SourceChips extends StatelessWidget {
  const _SourceChips({
    required this.viewModel,
    required this.groups,
    required this.active,
    required this.onSelected,
  });

  final GisMapViewModel viewModel;
  final List<PortalGroup> groups;
  final PortalGroup active;
  final ValueChanged<PortalGroup> onSelected;

  @override
  Widget build(BuildContext context) {
    // Two sources may share a name — a partner calling itself what the
    // county calls itself. They stay separate, and say how they differ.
    final seen = <String>{};
    final ambiguous = {
      for (final group in groups)
        if (!seen.add(group.publisher)) group.publisher,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final group in groups)
            FilterChip(
              selected: group.key == active.key,
              showCheckmark: false,
              onSelected: (_) => onSelected(group),
              avatar: Icon(_iconFor(group.tier), size: 18),
              label: Text(_label(group, ambiguous.contains(group.publisher))),
              tooltip: [
                _tierName(group.tier),
                ...group.serverLabels,
                if (group.isDiscovered)
                  'Found by searching for publishers here',
              ].join('\n'),
            ),
        ],
      ),
    );
  }

  /// The publisher, and how many of its layers are on.
  ///
  /// Said on the chip so a layer switched on from one source can be found
  /// again without opening every other.
  String _label(PortalGroup group, bool ambiguous) {
    final roots = {for (final portal in group.portals) portal.root};
    final on = viewModel.activeOverlays
        .where((overlay) => roots.contains(overlay.service.portal.root))
        .length;
    return [
      group.publisher,
      if (ambiguous) _tierName(group.tier).toLowerCase(),
      if (on > 0) '$on on',
    ].join(' · ');
  }
}

/// Who the selected source is and which servers its layers come from.
///
/// This is what tells two similarly named sources apart, and what says a
/// publisher found by live search was placed here by a guess.
class _SourceDetails extends StatelessWidget {
  const _SourceDetails({required this.group});

  final PortalGroup group;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final servers = group.serverLabels;
    final parts = [
      _tierName(group.tier),
      servers.length == 1
          ? servers.single
          : '${servers.length} servers: ${servers.join(', ')}',
      if (group.isDiscovered) 'found by searching for publishers here',
    ];
    return Padding(
      key: const Key('catalog-source-details'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Text(
        parts.join(' · '),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Every layer one source publishes, read from all its servers together.
class _GroupBody extends StatelessWidget {
  const _GroupBody({required this.viewModel, required this.group});

  final GisMapViewModel viewModel;
  final PortalGroup group;

  @override
  Widget build(BuildContext context) {
    final services = viewModel.servicesInGroup(group);
    final loading = viewModel.isLoadingGroup(group);
    final unreadable = group.portals
        .where(viewModel.portalUnreadable)
        .toList(growable: false);
    if (services.isEmpty) {
      if (loading || !viewModel.isGroupRead(group)) {
        return const Center(child: CircularProgressIndicator());
      }
      if (unreadable.length == group.portals.length) {
        return _Empty(
          message: group.portals.length == 1
              ? viewModel.portalMessage(group.portals.single) ??
                    'This catalogue could not be read.'
              : 'None of the ${group.portals.length} catalogues '
                    '${group.publisher} publishes could be read.',
        );
      }
      return const _Empty(message: 'This catalogue publishes no map layers.');
    }
    final pending = group.portals.where(viewModel.isLoadingPortal).length;
    final multiServer = group.serverLabels.length > 1;
    return Column(
      children: [
        if (loading) ...[
          const LinearProgressIndicator(minHeight: 2),
          _BodyNote(
            icon: Icons.downloading_outlined,
            message: pending == 1
                ? 'Reading 1 more server…'
                : 'Reading $pending more servers…',
          ),
        ],
        if (unreadable.isNotEmpty)
          _BodyNote(
            icon: Icons.warning_amber_outlined,
            message:
                'Could not read ${unreadable.length} of '
                '${group.portals.length} servers: '
                '${unreadable.map((portal) => portal.serverLabel).join(', ')}.',
          ),
        Expanded(
          child: _ThemedServiceList(
            viewModel: viewModel,
            services: services,
            showServer: multiServer,
            expandAll: false,
          ),
        ),
      ],
    );
  }
}

/// Matches for a search across every source that has been read.
///
/// Searching only the selected source meant guessing the publisher first,
/// which is the thing somebody searching does not know. Sources not yet read
/// are offered or read on submit rather than read on every keystroke: the
/// federal tier alone is dozens of requests.
class _SearchBody extends StatelessWidget {
  const _SearchBody({
    required this.viewModel,
    required this.groups,
    required this.query,
    required this.filterScope,
    required this.onFilterScope,
  });

  final GisMapViewModel viewModel;
  final List<PortalGroup> groups;
  final String query;
  final CatalogScope? filterScope;
  final ValueChanged<CatalogScope?> onFilterScope;

  @override
  Widget build(BuildContext context) {
    final unread = [
      for (final group in groups)
        if (!viewModel.isGroupRead(group) && !viewModel.isLoadingGroup(group))
          group,
    ];
    final loading = groups.any(viewModel.isLoadingGroup);
    final seenIds = <String>{};
    final allMatches = <CatalogService>[];
    for (final group in groups) {
      for (final service in viewModel.servicesInGroup(group)) {
        if (_matches(service, query) && seenIds.add(service.id)) {
          allMatches.add(service);
        }
        for (final sublayer in viewModel.sublayersOf(service)) {
          if (_matches(sublayer, query) && seenIds.add(sublayer.id)) {
            allMatches.add(sublayer);
          }
        }
      }
    }
    final availableScopes = [
      for (final scope in CatalogScope.values)
        if (allMatches.any((s) => _scopeOfTier(s.portal.tier) == scope)) scope,
    ];
    final activeScope =
        filterScope != null && availableScopes.contains(filterScope)
        ? filterScope
        : null;
    final services = activeScope == null
        ? allMatches
        : [
            for (final service in allMatches)
              if (_scopeOfTier(service.portal.tier) == activeScope) service,
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (loading) const LinearProgressIndicator(minHeight: 2),
        if (unread.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    unread.length == 1
                        ? '1 source not searched yet.'
                        : '${unread.length} sources not searched yet.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                TextButton.icon(
                  key: const Key('catalog-search-all'),
                  onPressed: viewModel.openUnreadPortals,
                  icon: const Icon(Icons.manage_search, size: 18),
                  label: const Text('Search them too'),
                ),
              ],
            ),
          ),
        if (availableScopes.length > 1 || activeScope != null)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    key: const ValueKey('catalog-search-scope-all'),
                    selected: activeScope == null,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    label: Text('All (${allMatches.length})'),
                    onSelected: (_) => onFilterScope(null),
                  ),
                ),
                for (final scope in availableScopes)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      key: ValueKey('catalog-search-scope-${scope.name}'),
                      selected: activeScope == scope,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${scope.label} (${allMatches.where((s) => _scopeOfTier(s.portal.tier) == scope).length})',
                      ),
                      onSelected: (selected) =>
                          onFilterScope(selected ? scope : null),
                    ),
                  ),
              ],
            ),
          ),
        Expanded(
          child: services.isEmpty
              ? _Empty(
                  message: loading
                      ? 'Searching…'
                      : 'No layer matches “$query”.',
                )
              : _ThemedServiceList(
                  viewModel: viewModel,
                  services: services,
                  showServer: true,
                  showPublisher: true,
                  // Opened, a theme builds every row at once; a broad query
                  // over a 1,370-service catalogue stays folded until chosen.
                  expandAll: services.length <= 100,
                ),
        ),
      ],
    );
  }

  static CatalogScope _scopeOfTier(PortalTier tier) => switch (tier) {
    PortalTier.city => CatalogScope.city,
    PortalTier.countyPortal || PortalTier.partner => CatalogScope.local,
    PortalTier.statewide => CatalogScope.state,
    PortalTier.national => CatalogScope.national,
  };

  static bool _matches(CatalogService service, String rawQuery) {
    final query = rawQuery.replaceAll('_', ' ');
    return service.name.toLowerCase().replaceAll('_', ' ').contains(query) ||
        service.title.toLowerCase().replaceAll('_', ' ').contains(query) ||
        service.portal.publisher.toLowerCase().contains(query) ||
        service.themes.any((theme) => theme.toLowerCase().contains(query)) ||
        _tierName(service.portal.tier).toLowerCase().contains(query) ||
        _shortTierName(service.portal.tier).toLowerCase().contains(query);
  }
}

class _ThemedServiceList extends StatelessWidget {
  const _ThemedServiceList({
    required this.viewModel,
    required this.services,
    required this.showServer,
    required this.expandAll,
    this.showPublisher = false,
  });

  final GisMapViewModel viewModel;
  final List<CatalogService> services;
  final bool showServer;
  final bool showPublisher;
  final bool expandAll;

  @override
  Widget build(BuildContext context) {
    final grouped = <String, List<CatalogService>>{};
    for (final service in services) {
      final theme = service.themes.isNotEmpty
          ? service.themes.first
          : primaryThemeOf(service.name);
      grouped.putIfAbsent(theme, () => []).add(service);
    }
    final order = [
      ...layerThemes.where(grouped.containsKey),
      if (grouped.containsKey('other')) 'other',
    ];

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 12),
      itemCount: order.length,
      itemBuilder: (context, index) {
        final theme = order[index];
        final entries = grouped[theme]!
          ..sort((a, b) {
            final byScore = civicRelevanceScore(
              b.name,
              tier: b.portal.tier,
            ).compareTo(civicRelevanceScore(a.name, tier: a.portal.tier));
            if (byScore != 0) return byScore;
            return a.title.toLowerCase().compareTo(b.title.toLowerCase());
          });
        final on = entries.where(viewModel.isOverlayActive).length;
        return ExpansionTile(
          // Keyed by theme so a search, which reorders and refilters the
          // themes, never hands one theme's expanded state to another.
          key: PageStorageKey('catalog-theme-$theme-$expandAll'),
          initiallyExpanded: expandAll || order.length <= 2 || on > 0,
          title: Text(theme == 'other' ? 'Everything else' : theme),
          subtitle: Text(
            on == 0
                ? '${entries.length} layers'
                : '${entries.length} layers · $on on',
          ),
          children: [
            for (final service in entries)
              _ServiceTile(
                viewModel: viewModel,
                service: service,
                showServer: showServer,
                showPublisher: showPublisher,
              ),
          ],
        );
      },
    );
  }
}

/// One layer, its origin, and — once switched on — what it is doing.
class _ServiceTile extends StatefulWidget {
  const _ServiceTile({
    required this.viewModel,
    required this.service,
    required this.showServer,
    required this.showPublisher,
  });

  final GisMapViewModel viewModel;
  final CatalogService service;
  final bool showServer;
  final bool showPublisher;

  @override
  State<_ServiceTile> createState() => _ServiceTileState();
}

class _ServiceTileState extends State<_ServiceTile> {
  bool _sublayersOpen = false;

  @override
  Widget build(BuildContext context) {
    final viewModel = widget.viewModel;
    final service = widget.service;
    final overlay = viewModel.activeOverlays
        .where((overlay) => overlay.id == service.id)
        .firstOrNull;
    final canExpandSublayers =
        service.type != 'ImageServer' && service.layerId == null;
    final activeChildren = canExpandSublayers
        ? viewModel.activeOverlays
              .where(
                (o) =>
                    o.service.layerId != null &&
                    o.service.portal.root == service.portal.root &&
                    o.service.name == service.name &&
                    o.service.type == service.type,
              )
              .length
        : 0;
    // Most useful first, because a long line is cut: what the layer is,
    // which publisher and server it came from, then the publisher's own
    // folder, which is often an internal name like TLMA_GIS_DONOTDELETE.
    final origin = [
      _kindOf(service),
      if (widget.showPublisher) _shortTierName(service.portal.tier),
      if (widget.showPublisher) service.portal.publisher,
      if (widget.showServer) service.portal.serverLabel,
      if (service.folder.isNotEmpty) service.folder,
      if (service.layerId != null) 'Layer ${service.layerId}',
      if (activeChildren > 0)
        '$activeChildren ${activeChildren == 1 ? 'sublayer' : 'sublayers'} on',
    ].join(' · ');
    final secondary = service.type == 'ImageServer'
        ? null
        : canExpandSublayers
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: ValueKey('sublayers-button-${service.id}'),
                visualDensity: VisualDensity.compact,
                tooltip: _sublayersOpen ? 'Hide sublayers' : 'Sublayers',
                icon: viewModel.isLoadingSublayers(service)
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : Icon(
                        _sublayersOpen
                            ? Icons.expand_less
                            : Icons.account_tree_outlined,
                        size: 20,
                      ),
                onPressed: () {
                  final opening = !_sublayersOpen;
                  setState(() => _sublayersOpen = opening);
                  if (opening) {
                    viewModel.loadSublayers(service);
                  }
                },
              ),
              _ParcelSourceMenu(viewModel: viewModel, service: service),
            ],
          )
        : _ParcelSourceMenu(viewModel: viewModel, service: service);
    final tile = CheckboxListTile(
      dense: true,
      value: overlay != null,
      onChanged: viewModel.overlaysAvailable
          ? (_) => viewModel.toggleOverlay(service)
          : null,
      secondary: secondary,
      title: Text(service.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(origin, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (overlay != null) OverlayStatusLine(overlay: overlay),
        ],
      ),
    );
    if (!canExpandSublayers || !_sublayersOpen) {
      return tile;
    }
    final sublayers = viewModel.sublayersOf(service);
    final message = viewModel.sublayerMessage(service);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tile,
        if (viewModel.isLoadingSublayers(service))
          const Padding(
            padding: EdgeInsets.fromLTRB(36, 0, 16, 8),
            child: LinearProgressIndicator(minHeight: 2),
          )
        else if (message != null)
          Padding(
            padding: const EdgeInsets.only(left: 20, bottom: 4),
            child: _BodyNote(icon: Icons.info_outline, message: message),
          )
        else
          for (final sublayer in sublayers) _sublayerTile(viewModel, sublayer),
      ],
    );
  }

  Widget _sublayerTile(GisMapViewModel viewModel, CatalogService sublayer) {
    final subOverlay = viewModel.activeOverlays
        .where((o) => o.id == sublayer.id)
        .firstOrNull;
    return CheckboxListTile(
      key: ValueKey('sublayer-tile-${sublayer.id}'),
      dense: true,
      contentPadding: const EdgeInsets.fromLTRB(36, 0, 16, 0),
      value: subOverlay != null,
      onChanged: viewModel.overlaysAvailable
          ? (_) => viewModel.toggleOverlay(sublayer)
          : null,
      title: Text(sublayer.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${_kindOf(sublayer)} · Layer ${sublayer.layerId}'),
          if (subOverlay != null) OverlayStatusLine(overlay: subOverlay),
        ],
      ),
    );
  }

  /// What the user gets from a service, rather than its ArcGIS type name.
  static String _kindOf(CatalogService service) => switch (service.render) {
    OverlayRender.exportImage => 'Map image',
    OverlayRender.imageServer => 'Imagery',
    OverlayRender.featureQuery => 'Features',
    OverlayRender.unsupported => service.type,
  };
}

class _ParcelSourceMenu extends StatelessWidget {
  const _ParcelSourceMenu({required this.viewModel, required this.service});

  final GisMapViewModel viewModel;
  final CatalogService service;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Parcel source options',
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'parcels', child: Text('Use as parcel source')),
      ],
      onSelected: (_) async {
        final message = await viewModel.useAsParcelSource(service);
        if (!context.mounted) return;
        // A root snackbar sits behind this modal sheet. Keep the result above
        // the catalogue so rejection reasons remain readable without closing
        // it.
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Parcel source'),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ActiveOverlayBar extends StatelessWidget {
  const _ActiveOverlayBar({
    required this.viewModel,
    required this.theme,
    this.onZoomToOverlay,
  });

  final GisMapViewModel viewModel;
  final ThemeData theme;
  final ValueChanged<ActiveOverlay>? onZoomToOverlay;

  @override
  Widget build(BuildContext context) {
    final active = viewModel.activeOverlays;
    return Material(
      color: theme.colorScheme.surfaceContainerHigh,
      child: ConstrainedBox(
        // Ten layers switched on must not push the catalogue off the pane.
        constraints: const BoxConstraints(maxHeight: 220),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      active.length == 1
                          ? '1 layer on'
                          : '${active.length} layers on',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  TextButton(
                    onPressed: viewModel.clearOverlays,
                    child: const Text('Turn all off'),
                  ),
                ],
              ),
              for (var index = active.length - 1; index >= 0; index--)
                _buildRow(context, active[index], index, active.length),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRow(
    BuildContext context,
    ActiveOverlay overlay,
    int modelIndex,
    int total,
  ) {
    final canZoom = onZoomToOverlay != null && overlay.usableExtent != null;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              OverlayLegendSwatch.forOverlay(overlay, size: 14),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      overlay.service.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    OverlayStatusLine(overlay: overlay),
                  ],
                ),
              ),
              if (canZoom)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => onZoomToOverlay!(overlay),
                  icon: const Icon(Icons.center_focus_weak, size: 16),
                  tooltip: 'Zoom to layer',
                ),
              if (total > 1) ...[
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: modelIndex < total - 1
                      ? () => viewModel.reorderOverlay(
                          modelIndex,
                          modelIndex + 1,
                        )
                      : null,
                  icon: const Icon(Icons.arrow_upward, size: 16),
                  tooltip: 'Draw above',
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 28,
                    height: 28,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: modelIndex > 0
                      ? () => viewModel.reorderOverlay(
                          modelIndex,
                          modelIndex - 1,
                        )
                      : null,
                  icon: const Icon(Icons.arrow_downward, size: 16),
                  tooltip: 'Draw below',
                ),
              ],
              IconButton(
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                padding: EdgeInsets.zero,
                onPressed: () => viewModel.toggleOverlay(overlay.service),
                icon: const Icon(Icons.close, size: 18),
                tooltip: 'Turn off',
              ),
            ],
          ),
          SizedBox(
            height: 28,
            child: Slider(
              value: overlay.opacity,
              onChanged: (value) => viewModel.setOverlayOpacity(overlay, value),
            ),
          ),
        ],
      ),
    );
  }
}

class _BodyNote extends StatelessWidget {
  const _BodyNote({required this.icon, required this.message});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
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
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(message, textAlign: TextAlign.center),
      ),
    );
  }
}

/// What the live search for other publishers is doing, in one line.
///
/// Worth a line of its own because the panel is otherwise indistinguishable
/// between "this county publishes nothing local" and "nobody has looked yet",
/// and those call for different things from the user — the first is an answer,
/// the second is a wait.
class _DiscoveryNote extends StatelessWidget {
  const _DiscoveryNote({required this.status});

  final PortalDiscoveryStatus status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (String? message, bool busy) = switch (status) {
      PortalDiscoveryStatus.searching => (
        'Searching for local catalogues…',
        true,
      ),
      PortalDiscoveryStatus.none => (
        'No local publisher found here; showing state and federal layers.',
        false,
      ),
      PortalDiscoveryStatus.unavailable => (
        'Could not search for local catalogues.',
        false,
      ),
      PortalDiscoveryStatus.idle ||
      PortalDiscoveryStatus.found => (null, false),
    };
    if (message == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: const Key('portal-discovery-note'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          if (busy)
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          if (busy) const SizedBox(width: 8),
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
    );
  }
}

IconData _iconFor(PortalTier tier) => switch (tier) {
  PortalTier.countyPortal => Icons.account_balance,
  PortalTier.city => Icons.location_city,
  PortalTier.partner => Icons.groups_outlined,
  PortalTier.statewide => Icons.map_outlined,
  PortalTier.national => Icons.public,
};

String _tierName(PortalTier tier) => switch (tier) {
  PortalTier.countyPortal => 'County government',
  PortalTier.city => 'City government',
  PortalTier.partner => 'Regional partner',
  PortalTier.statewide => 'State agency',
  PortalTier.national => 'Federal agency',
};

String _shortTierName(PortalTier tier) => switch (tier) {
  PortalTier.countyPortal => 'County',
  PortalTier.city => 'City',
  PortalTier.partner => 'Regional',
  PortalTier.statewide => 'State',
  PortalTier.national => 'Federal',
};
