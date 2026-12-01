import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/arcgis_json.dart';
import 'package:riverside_atlas/data/services/county_source.dart';
import 'package:riverside_atlas/data/services/layer_themes.dart';
import 'package:riverside_atlas/domain/models/area_selection.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/models/viewport_hierarchy.dart';
import 'package:riverside_atlas/ui/features/map/map_workspace.dart';

/// Incrementally samples every available catalogue, including inactive layers.
/// A page bounds network work and prompt size; subsequent calls continue it.
/// Discovery is independent of the stricter address/snapshot source selector.
final class FocusedGisDiscovery {
  FocusedGisDiscovery(this.client, {this.pageSize = 16, this.findPortals})
    : assert(pageSize > 0);

  final http.Client client;
  final int pageSize;
  final Future<List<GisPortal>> Function(CountySource county)? findPortals;
  _Scan? _scan;
  Future<Map<String, Object?>>? _pending;

  Future<Map<String, Object?>> inspect(
    MapWorkspace workspace, {
    String? sourceUrl,
    int fieldOffset = 0,
    String? topic,
  }) async {
    // Serialize callers, but capture the focus again after waiting: the user
    // may have changed counties while an earlier page was in flight.
    while (_pending != null) {
      await _pending;
    }
    final future = _inspect(
      workspace,
      sourceUrl: sourceUrl,
      fieldOffset: fieldOffset,
      topic: topic,
    );
    _pending = future;
    try {
      return await future;
    } finally {
      if (identical(_pending, future)) _pending = null;
    }
  }

  Future<Map<String, Object?>> _inspect(
    MapWorkspace workspace, {
    String? sourceUrl,
    int fieldOffset = 0,
    String? topic,
  }) async {
    final activeTopic = DiscoveryTopic.byId(topic);
    final model = workspace.requireViewModel;
    final selectedCounty = workspace.requireCounty;
    if (!model.overlaysAvailable) {
      return {
        'status': 'unavailable',
        'reason': 'GIS discovery needs live mode.',
      };
    }
    final area =
        model.areaSelection?.shape ??
        RectangleArea(model.visibleExtent ?? selectedCounty.extent);
    final bounds = area.bounds;
    final center = LatLng(
      (bounds.north + bounds.south) / 2,
      (bounds.east + bounds.west) / 2,
    );
    final county = selectedCounty.extent.contains(center)
        ? selectedCounty
        : CountySources.nearest(center);
    final local = county == selectedCounty;
    final geometry = jsonEncode({
      'rings': [
        [
          for (final p in [...area.ring, area.ring.first])
            [p.longitude, p.latitude],
        ],
      ],
      'spatialReference': {'wkid': 4326},
    });
    bool focusIsCurrent() =>
        !model.disposed &&
        model.overlaysAvailable &&
        identical(workspace.viewModel, model) &&
        (model.areaSelection?.shape ??
                    RectangleArea(model.visibleExtent ?? selectedCounty.extent))
                .ring
                .toString() ==
            area.ring.toString();
    final zoomScope = model.zoomScope;
    final key = '${county?.fips}|${zoomScope.name}|$geometry';
    var scan = _scan;
    if (scan == null || scan.key != key || !identical(scan.model, model)) {
      scan = _scan = _Scan(key, model, geometry);
      if (county?.layers case final layers?) {
        final parcelUrl = layers.parcelQuery.toString().replaceFirst(
          RegExp(r'/query$'),
          '',
        );
        final svcMatch = RegExp(
          r'/rest/services/(.+)/(?:MapServer|FeatureServer)/\d+$',
          caseSensitive: false,
        ).firstMatch(parcelUrl);
        final serviceName = svcMatch?[1] ?? '';
        final parcelTier = county!.isStatewideSourced
            ? PortalTier.statewide
            : county.detectedParcels != null
            ? PortalTier.partner
            : PortalTier.countyPortal;
        final parcelOrigin = county.detectedParcels != null
            ? PortalOrigin.discovered
            : PortalOrigin.registered;
        if (zoomScope.index >= MapZoomScope.county.index &&
            zoomScope.allowsTier(parcelTier)) {
          scan.add(
            _Job(
              parcelUrl,
              county.detectedParcels?.publisherLabel ?? layers.parcelQuery.host,
              _Kind.layer,
              tier: parcelTier,
              origin: parcelOrigin,
              portalKey: layers.parcelQuery.host,
              serviceName: serviceName,
              label: serviceName,
              seed: true,
            ),
          );
        }
      }
    }
    // A viewport outside the selected county can still discover its publishers.
    if (!local && county != null && !scan.regionalSearchStarted) {
      scan.regionalSearchStarted = true;
      for (final portal in [
        ...county.portals,
        for (final city in county.cities)
          if (city.bounds.intersects(bounds)) ...city.portals,
      ]) {
        if (!zoomScope.allowsTier(portal.tier)) continue;
        scan.add(
          _Job(
            portal.root,
            portal.publisher,
            _Kind.catalogue,
            tier: portal.tier,
            origin: portal.origin,
            portalKey: portal.aliasKey,
          ),
        );
      }
      if (findPortals != null && zoomScope.index >= MapZoomScope.county.index) {
        try {
          for (final portal in await findPortals!(county)) {
            if (!zoomScope.allowsTier(portal.tier)) continue;
            scan.add(
              _Job(
                portal.root,
                portal.publisher,
                _Kind.catalogue,
                tier: portal.tier,
                origin: portal.origin,
                portalKey: portal.aliasKey,
              ),
            );
          }
        } on Object {
          scan.failures++;
        }
      }
    }
    if (local && zoomScope.index >= MapZoomScope.county.index) {
      await model.discoverPortals();
    }
    // Newly discovered city/county portals join the same scan without
    // discarding samples already read for this focus.
    for (final portal in model.portals.where(
      (p) =>
          zoomScope.allowsTier(p.tier) &&
          (local || p.tier == PortalTier.national),
    )) {
      scan.add(
        _Job(
          portal.root,
          portal.publisher,
          _Kind.catalogue,
          tier: portal.tier,
          origin: portal.origin,
          portalKey: portal.aliasKey,
        ),
      );
    }
    final current = scan;
    if (sourceUrl == null &&
        current.queue.isEmpty &&
        current.failedJobs.isNotEmpty) {
      current.queue.addAll(current.failedJobs);
      current.failedJobs.clear();
      current.failures = 0;
    }
    final page = <Map<String, Object?>>[];
    var remaining = pageSize;
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    Future<void> visit(_Job job) async {
      try {
        final result = await _visit(
          current,
          job,
          fieldOffset: sourceUrl == null ? 0 : fieldOffset,
        );
        if (result != null) {
          page.add(result);
          if (sourceUrl != null) return;
          current.checked++;
          if (result['status'] == 'sampled') {
            current.findingCount++;
            final summary = <String, Object?>{
              for (final entry in result.entries)
                if (entry.key != 'fields') entry.key: entry.value,
            };
            if (current.findings.length < 60) {
              current.findings.add(summary);
            } else {
              var worstIndex = -1;
              var worstScore = summary['relevanceScore'] as int? ?? 0;
              for (var i = 0; i < current.findings.length; i++) {
                final score =
                    current.findings[i]['relevanceScore'] as int? ?? 0;
                if (score < worstScore) {
                  worstScore = score;
                  worstIndex = i;
                }
              }
              if (worstIndex >= 0) {
                current.findings[worstIndex] = summary;
              }
            }
          }
        }
      } on Object {
        current.failures++;
        if (sourceUrl == null) current.failedJobs.add(job);
        page.add({
          'sourceUrl': job.url,
          'status': 'unavailable',
          'reason': 'Publisher request failed.',
        });
      }
    }

    if (sourceUrl != null) {
      final job = current.jobs[sourceUrl.toLowerCase()];
      if (job == null || job.kind != _Kind.layer || fieldOffset < 0) {
        return {
          'status': 'invalidRequest',
          'note':
              'Use a discovered layer sourceUrl and a nonnegative fieldOffset.',
        };
      }
      await visit(job);
    } else {
      while (focusIsCurrent() &&
          remaining > 0 &&
          current.queue.isNotEmpty &&
          DateTime.now().isBefore(deadline)) {
        final batchCount = remaining < 4 ? remaining : 4;
        final batch = <_Job>[
          for (var i = 0; i < batchCount && current.queue.isNotEmpty; i++)
            current.takeNext(activeTopic),
        ];
        remaining -= batch.length;
        await Future.wait(batch.map(visit));
      }
    }
    if (!focusIsCurrent()) {
      return {
        'status': 'focusChanged',
        'note': 'Discard these results and inspect the current focus again.',
      };
    }
    return {
      'status': current.queue.isEmpty ? 'complete' : 'partial',
      'zoomScope': zoomScope.name,
      'county': county?.displayName ?? 'Visible map area',
      'focus': model.areaSelection == null
          ? 'visible extent (county before first viewport)'
          : area.description,
      'bounds': {
        'west': area.bounds.west,
        'south': area.bounds.south,
        'east': area.bounds.east,
        'north': area.bounds.north,
      },
      if (activeTopic != null) 'activeTopic': activeTopic.id,
      'layersInspected': current.checked,
      'failedRequests': current.failures,
      'unsupportedServices': current.unsupported,
      'portalDiscoveryStatus': model.discoveryStatus.name,
      'pendingEntries': current.queue.length,
      'hasMore': current.queue.isNotEmpty,
      'findings': List.of(current.findings),
      'findingsOmitted': current.findingCount - current.findings.length,
      'sampledLayers': page,
      'note':
          'At most 5 records per spatial layer, not a parcel or owner census. '
          'Owner field names describe the publisher schema. '
          'Tables have schema only and cannot be assigned to this area without a verified join. '
          'Complete means all enumerated entries were attempted; failures and unavailable sources remain gaps. '
          'Call discover_area_data again while hasMore is true.',
    };
  }

  Future<Map<String, Object?>?> _visit(
    _Scan scan,
    _Job job, {
    int fieldOffset = 0,
  }) async {
    final data = await _read(job.url);
    if (job.kind == _Kind.catalogue) {
      for (final folder
          in (data['folders'] as List? ?? []).whereType<String>()) {
        scan.add(
          _Job(
            '${job.url}/$folder',
            job.publisher,
            _Kind.catalogue,
            tier: job.tier,
            origin: job.origin,
            portalKey: job.portalKey,
            label: '${job.label} $folder'.trim(),
          ),
        );
      }
      final root = Uri.parse(job.url);
      final marker = root.path.toLowerCase().indexOf('/rest/services');
      final base = marker < 0
          ? job.url
          : root
                .replace(
                  path: root.path.substring(
                    0,
                    marker + '/rest/services'.length,
                  ),
                )
                .toString();
      for (final service
          in (data['services'] as List? ?? []).whereType<Map>()) {
        final svcName = service['name']?.toString() ?? '';
        final svcType = service['type']?.toString() ?? '';
        if (svcName.isEmpty) continue;
        if (svcType == 'MapServer' || svcType == 'FeatureServer') {
          scan.add(
            _Job(
              '$base/$svcName/$svcType',
              job.publisher,
              _Kind.service,
              tier: job.tier,
              origin: job.origin,
              portalKey: job.portalKey,
              serviceName: svcName,
              label: svcName,
            ),
          );
        } else {
          scan.unsupported++;
        }
      }
      return null;
    }
    if (job.kind == _Kind.service && data['fields'] is! List) {
      for (final layer in (data['layers'] as List? ?? []).whereType<Map>()) {
        if (layer['id'] is num && layer['type'] != 'Group Layer') {
          scan.add(
            _Job(
              '${job.url}/${layer['id']}',
              job.publisher,
              _Kind.layer,
              tier: job.tier,
              origin: job.origin,
              portalKey: job.portalKey,
              serviceName: job.serviceName,
              label: '${job.serviceName} ${layer['name'] ?? ''}'.trim(),
            ),
          );
        }
      }
      for (final table in (data['tables'] as List? ?? []).whereType<Map>()) {
        if (table['id'] is num) {
          scan.add(
            _Job(
              '${job.url}/${table['id']}',
              job.publisher,
              _Kind.layer,
              tier: job.tier,
              origin: job.origin,
              portalKey: job.portalKey,
              serviceName: job.serviceName,
              label: '${job.serviceName} ${table['name'] ?? ''}'.trim(),
              isTable: true,
            ),
          );
        }
      }
      return null;
    }
    final fields = (data['fields'] as List? ?? []).whereType<Map>().toList();
    final parcelFields = fields
        .where((f) => _parcelField(f))
        .map((f) => '${f['name']}')
        .toList();
    final owners = fields
        .where((f) => _ownerField(f))
        .map((f) => '${f['name']}')
        .toList();
    final visibleFields = fields.skip(fieldOffset).take(24).toList();
    final nextField = fieldOffset + visibleFields.length;
    final layerName = data['name']?.toString() ?? '';
    final themes = themesForLayer(
      serviceName: job.serviceName,
      layerName: layerName,
    );
    final primaryTheme = themes.isEmpty ? 'other' : themes.first;
    final hasDescription =
        (data['description']?.toString().trim() ?? '').isNotEmpty;
    final subject = '${job.serviceName} $layerName'.trim();
    final baseScore = civicRelevanceScore(
      subject,
      tier: job.tier,
      hasOwnerFields: owners.isNotEmpty,
      hasDescription: hasDescription,
    );
    final result = <String, Object?>{
      'sourceUrl': job.url,
      'publisher': job.publisher,
      'tier': job.tier.name,
      'origin': job.origin.name,
      'layer': data['name'],
      'geometryType': data['geometryType'],
      'themes': themes,
      'primaryTheme': primaryTheme,
      'relevanceScore': baseScore,
      'parcelIdFields': parcelFields,
      'ownerFields': owners,
      'fields': [
        for (final field in visibleFields)
          {
            'name': field['name'],
            'alias': field['alias'],
            'type': field['type'],
          },
      ],
      'fieldOffset': fieldOffset,
      'nextFieldOffset': nextField < fields.length ? nextField : null,
      'fieldCount': fields.length,
    };
    if (data['geometryType'] == null) {
      return {
        ...result,
        'status': 'schemaOnly',
        'note':
            'Nonspatial table: area association requires a verified parcel-ID join.',
      };
    }
    final capabilities = data['capabilities']?.toString().toLowerCase();
    if (capabilities != null &&
        !capabilities.split(',').map((s) => s.trim()).contains('query')) {
      return {
        ...result,
        'status': 'unavailable',
        'note': 'Layer does not advertise Query capability.',
      };
    }
    final sample = await _read('${job.url}/query', {
      'where': '1=1',
      'geometry': scan.geometry,
      'geometryType': 'esriGeometryPolygon',
      'inSR': '4326',
      'spatialRel': 'esriSpatialRelIntersects',
      if (data['objectIdField'] case final String oid) 'outFields': oid,
      'outSR': '4326',
      'returnGeometry': 'true',
      'geometryPrecision': '6',
      'resultRecordCount': '5',
    });
    if (sample['features'] is! List) {
      throw const FormatException('No feature list returned');
    }
    final rows = arcGisFeatures(sample).take(5).toList();
    final parcelHint =
        parcelFields.isNotEmpty || _priority('${data['name']}') > 0;
    final polygon = data['geometryType'] == 'esriGeometryPolygon';
    final parcelCandidate =
        polygon &&
        parcelHint &&
        rows.any(
          (f) => arcGisRings(arcGisObject(f['geometry'])['rings']).isNotEmpty,
        );
    final relevanceScore = civicRelevanceScore(
      subject,
      tier: job.tier,
      parcelOutlineCandidate: parcelCandidate,
      hasOwnerFields: owners.isNotEmpty,
      hasDescription: hasDescription,
    );
    return {
      ...result,
      'relevanceScore': relevanceScore,
      'status': rows.isEmpty ? 'emptySample' : 'sampled',
      'sampleCount': rows.length,
      'sampleLimited':
          sample['exceededTransferLimit'] == true || rows.length >= 5,
      'parcelOutlineCandidate': parcelCandidate,
      'outlineEvidence': polygon && parcelHint
          ? 'Parcel-like schema/title; polygon geometry checked in area sample. Review before adopting.'
          : null,
    };
  }

  Future<Map<String, Object?>> _read(
    String url, [
    Map<String, String> parameters = const {},
  ]) async {
    final response = await client
        .get(
          Uri.parse(url).replace(queryParameters: {'f': 'json', ...parameters}),
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw StateError('HTTP ${response.statusCode}');
    }
    final data = jsonDecode(response.body);
    if (data is! Map<String, Object?>) {
      throw const FormatException('Invalid ArcGIS response');
    }
    if (data['error'] != null) throw StateError('ArcGIS: ${data['error']}');
    return data;
  }
}

enum _Kind { catalogue, service, layer }

final class _Job {
  const _Job(
    this.url,
    this.publisher,
    this.kind, {
    required this.tier,
    this.origin = PortalOrigin.registered,
    this.portalKey = '',
    this.serviceName = '',
    this.label = '',
    this.isTable = false,
    this.seed = false,
    this.sequence = 0,
  });

  final String url;
  final String publisher;
  final _Kind kind;
  final PortalTier tier;
  final PortalOrigin origin;
  final String portalKey;
  final String serviceName;
  final String label;
  final bool isTable;
  final bool seed;
  final int sequence;

  _Job withSequence(int sequence) => _Job(
    url,
    publisher,
    kind,
    tier: tier,
    origin: origin,
    portalKey: portalKey,
    serviceName: serviceName,
    label: label,
    isTable: isTable,
    seed: seed,
    sequence: sequence,
  );
}

final class _Scan {
  _Scan(this.key, this.model, this.geometry);
  final String key, geometry;
  final Object model;
  final queue = <_Job>[];
  final failedJobs = <_Job>[];
  bool regionalSearchStarted = false;
  final jobs = <String, _Job>{};
  final findings = <Map<String, Object?>>[];
  final portalVisits = <String, int>{};
  int _nextSequence = 0;
  int checked = 0, failures = 0, unsupported = 0, findingCount = 0;

  void add(_Job job) {
    final key = job.url.toLowerCase();
    if (jobs.containsKey(key)) return;
    final sequenced = job.withSequence(_nextSequence++);
    jobs[key] = sequenced;
    queue.add(sequenced);
  }

  _Job takeNext(DiscoveryTopic? activeTopic) {
    var bestIndex = 0;
    var bestScore = _jobPriority(queue.first, activeTopic);
    for (var i = 1; i < queue.length; i++) {
      final candidate = queue[i];
      final score = _jobPriority(candidate, activeTopic);
      if (score > bestScore ||
          (score == bestScore &&
              candidate.sequence < queue[bestIndex].sequence)) {
        bestIndex = i;
        bestScore = score;
      }
    }
    final chosen = queue.removeAt(bestIndex);
    if (chosen.portalKey.isNotEmpty) {
      portalVisits[chosen.portalKey] =
          (portalVisits[chosen.portalKey] ?? 0) + 1;
    }
    return chosen;
  }

  int _jobPriority(_Job job, DiscoveryTopic? activeTopic) {
    var score = 0;
    if (job.seed) {
      score += 2500;
    }
    if (activeTopic != null) {
      if (!job.isTable &&
          job.label.isNotEmpty &&
          activeTopic.matchesSubject(job.label)) {
        score += job.kind == _Kind.catalogue ? 1600 : 2000;
      } else if (job.kind == _Kind.catalogue &&
          activeTopic.matchesPublisher(job.publisher)) {
        score += 1400;
      }
    }
    if (job.isTable) {
      score += 50;
    } else {
      score += switch (job.kind) {
        _Kind.layer => 400,
        _Kind.service => 300,
        _Kind.catalogue => 200,
      };
    }
    if (!job.isTable && _priority(job.label) > 0) {
      score += 900;
    }
    score += civicRelevanceScore(job.label, tier: job.tier);
    if (job.portalKey.isNotEmpty) {
      score -= (portalVisits[job.portalKey] ?? 0) * 120;
    }
    return score;
  }
}

String _key(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
int _priority(String s) =>
    RegExp('parcel|cadastr|assessor|taxlot', caseSensitive: false).hasMatch(s)
    ? 1
    : 0;
bool _parcelField(Map f) => [f['name'], f['alias']].any(
  (v) => RegExp(
    r'^(apn|ain|pin|pin(num|number)?|parcel(id|number|no|apn)|taxparcelid|assessorparcelnumber|prclnum|propertyid)$',
  ).hasMatch(_key('$v')),
);
bool _ownerField(Map f) => [f['name'], f['alias']].any((v) {
  final key = _key('$v');
  if (RegExp(
    r'addr|mail|city|state|zip|type|code|status|percent|date|phone|email|id$',
  ).hasMatch(key)) {
    return false;
  }
  return RegExp(
    r'^(owner(s|name)?[0-9]*|owner(first|last|full)name|ownernm[0-9]*|ownname[0-9]*|taxownername|deedholder|proprietor|vestedowner)$',
  ).hasMatch(key);
});
