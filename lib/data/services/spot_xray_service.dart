import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/arcgis_json.dart';
import 'package:riverside_atlas/data/services/layer_themes.dart';
import 'package:riverside_atlas/domain/models/catalog_layer.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';
import 'package:riverside_atlas/domain/models/spot_xray.dart';
import 'package:riverside_atlas/domain/repositories/gis_repositories.dart';

/// Samples multiple agencies at a single coordinate to answer "What covers this
/// spot?".
///
/// Uses `/identify` on root `MapServer` services (catching non-queryable map
/// layers without N+1 sublayer queries) and `/query` on `FeatureServer` and
/// leaf sublayers, while scheduling across City, County, State, and Federal
/// catalogues in bounded pages.
final class SpotXrayService implements SpotXrayRepository {
  /// Creates a spot X-ray service over [client].
  SpotXrayService(this.client, {this.catalog, this.pageSize = 12})
    : assert(pageSize > 0);

  /// Shared HTTP client.
  final http.Client client;

  /// Optional catalogue cache reused when enumerating services.
  final LayerCatalogRepository? catalog;

  /// Maximum spatial layer checks attempted per call.
  final int pageSize;

  _SpotScan? _scan;

  static final _scratchPattern = RegExp(
    r'(?:^|[/_-])(anno|annotation|donotdelete|do_not_delete|scratch|staging|'
    r'form_?\d+)(?:$|[/_-])',
    caseSensitive: false,
  );

  static final _ownerFieldPattern = RegExp(
    r'owner|own_?n|assesse|taxpayer|grantee|grantor|care_?of|mail_?name',
    caseSensitive: false,
  );

  static const _systemFields = <String>{
    'OBJECTID',
    'OBJECTID_1',
    'FID',
    'GLOBALID',
    'SHAPE',
    'SHAPE_AREA',
    'SHAPE_LENGTH',
    'SHAPE__AREA',
    'SHAPE__LENGTH',
    'SHAPE.AREA',
    'SHAPE.LEN',
    'SHAPE.STAREA()',
    'SHAPE.STLENGTH()',
  };

  @override
  Future<SpotXrayReport> inspectSpot({
    required LatLng point,
    required List<GisPortal> portals,
    List<CatalogService> seedServices = const [],
    String? countyName,
    bool continuePrevious = false,
  }) async {
    final key =
        '${point.latitude.toStringAsFixed(6)},${point.longitude.toStringAsFixed(6)}';
    var scan = _scan;
    if (!continuePrevious || scan == null || scan.key != key) {
      scan = _scan = _SpotScan(key: key, point: point, countyName: countyName);
      for (final service in seedServices) {
        if (!service.isDrawable || service.type == 'ImageServer') continue;
        if (_isScratchName(service.name)) continue;
        scan.add(
          _SpotJob(
            id: service.id.toLowerCase(),
            kind: service.layerId != null
                ? _SpotJobKind.sublayer
                : _SpotJobKind.service,
            portal: service.portal,
            service: service,
            subject: '${service.name} ${service.layerTitle ?? ''}'.trim(),
            seed: true,
          ),
        );
      }
      for (final portal in portals) {
        scan.add(
          _SpotJob(
            id: portal.root.toLowerCase(),
            kind: _SpotJobKind.catalogue,
            portal: portal,
            subject: portal.publisher,
          ),
        );
      }
    }

    if (continuePrevious && scan.queue.isEmpty && scan.failedJobs.isNotEmpty) {
      scan.queue.addAll(scan.failedJobs);
      scan.failedJobs.clear();
      scan.failures = 0;
    }

    var remainingSpatial = pageSize;
    var remainingVisits = 24;
    var catalogueOpensThisPage = 0;
    final deadline = DateTime.now().add(const Duration(seconds: 15));

    Future<void> runJob(_SpotJob job) async {
      try {
        switch (job.kind) {
          case _SpotJobKind.catalogue:
            await _enumeratePortal(scan!, job.portal);
          case _SpotJobKind.service:
            await _inspectService(scan!, job);
          case _SpotJobKind.sublayer:
            await _inspectSublayer(scan!, job);
        }
      } on Object {
        scan!.failures++;
        scan.failedJobs.add(job);
      }
    }

    while (remainingSpatial > 0 &&
        remainingVisits > 0 &&
        scan.queue.isNotEmpty &&
        DateTime.now().isBefore(deadline)) {
      final batch = <_SpotJob>[];
      while (batch.length < 4 &&
          batch.length < remainingVisits &&
          scan.queue.isNotEmpty) {
        final hasSpatial = scan.queue.any(
          (j) => j.kind != _SpotJobKind.catalogue,
        );
        final preferSpatial = hasSpatial && catalogueOpensThisPage >= 8;
        final next = scan.takeNext(preferSpatial: preferSpatial);
        scan.portalVisits[next.portal.aliasKey] =
            (scan.portalVisits[next.portal.aliasKey] ?? 0) + 1;
        final isSpatialJob =
            next.kind == _SpotJobKind.sublayer ||
            (next.kind == _SpotJobKind.service &&
                next.service?.type == 'MapServer');
        if (isSpatialJob) {
          remainingSpatial--;
        } else {
          catalogueOpensThisPage++;
        }
        remainingVisits--;
        batch.add(next);
        if (remainingSpatial <= 0) break;
      }
      await Future.wait(batch.map(runJob));
    }

    final hits = scan.hitsById.values.toList()
      ..sort((a, b) {
        final byScore = b.relevanceScore.compareTo(a.relevanceScore);
        if (byScore != 0) return byScore;
        return a.service.title.toLowerCase().compareTo(
          b.service.title.toLowerCase(),
        );
      });

    final hasMore = scan.queue.isNotEmpty;
    final status = hasMore
        ? SpotXrayStatus.partial
        : (scan.checked == 0 && scan.failures > 0)
        ? SpotXrayStatus.unavailable
        : SpotXrayStatus.ready;

    return SpotXrayReport(
      point: point,
      status: status,
      hits: hits,
      sourcesChecked: scan.checked,
      failedRequests: scan.failures,
      hasMore: hasMore,
      countyName: scan.countyName,
      message: null,
    );
  }

  Future<void> _enumeratePortal(_SpotScan scan, GisPortal portal) async {
    final List<CatalogService> services;
    if (catalog case final repo?) {
      services = await repo.listServices(portal);
    } else {
      services = await _readPortalServices(portal);
    }
    for (final service in services) {
      if (!service.isDrawable || service.type == 'ImageServer') continue;
      if (_isScratchName(service.name)) continue;
      scan.add(
        _SpotJob(
          id: service.id.toLowerCase(),
          kind: _SpotJobKind.service,
          portal: service.portal,
          service: service,
          subject: service.name,
        ),
      );
    }
  }

  Future<List<CatalogService>> _readPortalServices(GisPortal portal) async {
    final root = await _getJson(Uri.parse(portal.root));
    final list = <CatalogService>[..._parseServices(portal, root['services'])];
    final folders = [
      for (final f in root['folders'] as List<Object?>? ?? const [])
        if (f is String) f,
    ];
    final folderResponses = await Future.wait([
      for (final folder in folders.take(8))
        _getJson(
          Uri.parse('${portal.root}/$folder'),
        ).catchError((_) => const <String, Object?>{}),
    ]);
    for (final data in folderResponses) {
      list.addAll(_parseServices(portal, data['services']));
    }
    return list;
  }

  List<CatalogService> _parseServices(GisPortal portal, Object? raw) {
    if (raw is! List<Object?>) return const [];
    return [
      for (final entry in raw.whereType<Map<String, Object?>>())
        if (entry['name'] case final String name)
          if (entry['type'] case final String type)
            CatalogService(
              portal: portal,
              name: name,
              type: type,
              themes: themesOf(name),
            ),
    ];
  }

  Future<void> _inspectService(_SpotScan scan, _SpotJob job) async {
    final service = job.service!;
    if (service.type == 'MapServer') {
      await _identifyMapServer(scan, service);
      return;
    }
    final Map<String, Object?> metadata;
    if (catalog case final repo?) {
      metadata = await repo.describe(service);
    } else {
      metadata = await _getJson(service.uri);
    }
    final layers = metadata['layers'];
    if (layers is! List<Object?>) {
      // Feature service might point directly to a single layer endpoint.
      if (metadata['fields'] is List) {
        await _queryFeatureEndpoint(
          scan,
          service,
          service.uri,
          geometryType: metadata['geometryType']?.toString(),
        );
      }
      return;
    }
    var queued = 0;
    for (final rawLayer in layers.whereType<Map<String, Object?>>()) {
      if (queued >= 4) break;
      final id = arcGisNullableInt(rawLayer['id']);
      if (id == null ||
          rawLayer['subLayerIds'] != null ||
          rawLayer['type'] == 'Group Layer') {
        continue;
      }
      final subName = rawLayer['name']?.toString();
      if (_isScratchName(subName ?? '')) continue;
      final sublayer = CatalogService(
        portal: service.portal,
        name: service.name,
        type: service.type,
        layerId: id,
        layerTitle: subName,
        themes: themesForLayer(serviceName: service.name, layerName: subName),
      );
      scan.add(
        _SpotJob(
          id: sublayer.id.toLowerCase(),
          kind: _SpotJobKind.sublayer,
          portal: sublayer.portal,
          service: sublayer,
          subject: '${sublayer.name} ${sublayer.layerTitle ?? ''}'.trim(),
          seed: job.seed,
        ),
      );
      queued++;
    }
  }

  Future<void> _identifyMapServer(_SpotScan scan, CatalogService service) async {
    final point = scan.point;
    final delta = 0.01;
    final endpoint = Uri.parse('${service.serviceUri}/identify');
    final json = await _getJson(
      endpoint,
      params: {
        'f': 'json',
        'geometry': '${point.longitude},${point.latitude}',
        'geometryType': 'esriGeometryPoint',
        'sr': '4326',
        'layers': 'all',
        'tolerance': '3',
        'mapExtent':
            '${point.longitude - delta},${point.latitude - delta},'
            '${point.longitude + delta},${point.latitude + delta}',
        'imageDisplay': '800,600,96',
        'returnGeometry': 'false',
      },
    );
    final rawResults = json['results'];
    if (rawResults is! List<Object?>) {
      throw const FormatException('Missing identify results list');
    }
    scan.checked++;
    final grouped = <int, List<Map<String, Object?>>>{};
    for (final row in rawResults.whereType<Map<String, Object?>>()) {
      final layerId = arcGisNullableInt(row['layerId']);
      if (layerId == null) continue;
      grouped.putIfAbsent(layerId, () => []).add(row);
    }
    for (final entry in grouped.entries) {
      final first = entry.value.first;
      final layerName = arcGisString(
        first['layerName'],
        fallback: 'Layer ${entry.key}',
      );
      if (_isScratchName(layerName)) continue;
      final attrs = arcGisObject(first['attributes']);
      final filtered = _filterAttributes(attrs);
      final themes = themesForLayer(
        serviceName: service.name,
        layerName: layerName,
      );
      final subService = CatalogService(
        portal: service.portal,
        name: service.name,
        type: 'MapServer',
        layerId: entry.key,
        layerTitle: layerName,
        queryable: false,
        themes: List.unmodifiable(themes),
      );
      final score = civicRelevanceScore(
        '${service.name} $layerName',
        tier: service.portal.tier,
        hasDescription: filtered.preview.isNotEmpty,
      );
      scan.recordHit(
        SpotLayerHit(
          service: subService,
          matchCount: entry.value.length,
          previewFields: filtered.preview,
          populatedFieldNames: filtered.fieldNames,
          geometryType: first['geometryType']?.toString(),
          relevanceScore: score,
        ),
      );
    }
  }

  Future<void> _inspectSublayer(_SpotScan scan, _SpotJob job) async {
    final service = job.service!;
    await _queryFeatureEndpoint(scan, service, service.uri);
  }

  Future<void> _queryFeatureEndpoint(
    _SpotScan scan,
    CatalogService service,
    Uri endpoint, {
    String? geometryType,
  }) async {
    final point = scan.point;
    const epsilon = 0.00012;
    final queryUri = Uri.parse('$endpoint/query');
    final json = await _postJson(queryUri, {
      'where': '1=1',
      'geometry':
          '${point.longitude - epsilon},${point.latitude - epsilon},'
          '${point.longitude + epsilon},${point.latitude + epsilon}',
      'geometryType': 'esriGeometryEnvelope',
      'inSR': '4326',
      'spatialRel': 'esriSpatialRelIntersects',
      'outFields': '*',
      'returnGeometry': 'false',
      'resultRecordCount': '5',
      'f': 'json',
    });
    if (json['features'] is! List<Object?>) {
      throw const FormatException('Missing query features list');
    }
    scan.checked++;
    final features = arcGisFeatures(json);
    if (features.isEmpty) return;

    final firstAttrs = arcGisObject(features.first['attributes']);
    final filtered = _filterAttributes(firstAttrs);
    final geom = geometryType ?? json['geometryType']?.toString();
    final score = civicRelevanceScore(
      '${service.name} ${service.layerTitle ?? ''}'.trim(),
      tier: service.portal.tier,
      hasDescription: filtered.preview.isNotEmpty,
    );
    scan.recordHit(
      SpotLayerHit(
        service: service,
        matchCount: features.length,
        previewFields: filtered.preview,
        populatedFieldNames: filtered.fieldNames,
        geometryType: geom,
        relevanceScore: score,
      ),
    );
  }

  ({List<({String field, String value})> preview, List<String> fieldNames})
  _filterAttributes(Map<String, Object?> attributes) {
    final preview = <({String field, String value})>[];
    final fieldNames = <String>[];
    for (final entry in attributes.entries) {
      final key = entry.key.trim();
      if (key.isEmpty) continue;
      if (_systemFields.contains(key.toUpperCase())) continue;
      if (_ownerFieldPattern.hasMatch(key)) continue;
      final rawVal = entry.value;
      if (rawVal == null) continue;
      final text = rawVal.toString().trim();
      if (text.isEmpty || text.toLowerCase() == 'null') continue;

      if (fieldNames.length < 16) {
        fieldNames.add(key);
      }
      if (preview.length < 6) {
        final clipped = text.length > 120
            ? '${text.substring(0, 117)}\u2026'
            : text;
        preview.add((field: key, value: clipped));
      }
    }
    return (preview: preview, fieldNames: fieldNames);
  }

  Future<Map<String, Object?>> _getJson(
    Uri uri, {
    Map<String, String> params = const {'f': 'json'},
  }) async {
    final target = uri.replace(
      queryParameters: {...uri.queryParameters, ...params},
    );
    final response = await client
        .get(target, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 15));
    return _decodeResponse(response);
  }

  Future<Map<String, Object?>> _postJson(
    Uri uri,
    Map<String, String> body,
  ) async {
    final response = await client
        .post(
          uri,
          headers: const {'User-Agent': 'RiversideAtlas/1.0 (GIS prototype)'},
          body: body,
        )
        .timeout(const Duration(seconds: 15));
    return _decodeResponse(response);
  }

  Map<String, Object?> _decodeResponse(http.Response response) {
    if (response.statusCode != 200) {
      throw http.ClientException(
        'The GIS service returned HTTP ${response.statusCode}.',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Invalid JSON object from GIS service');
    }
    if (decoded['error'] case final Map<String, Object?> error) {
      throw FormatException(
        arcGisString(error['message'], fallback: 'ArcGIS service error'),
      );
    }
    return decoded;
  }

  static bool _isScratchName(String name) => _scratchPattern.hasMatch(name);
}

enum _SpotJobKind { catalogue, service, sublayer }

final class _SpotJob {
  _SpotJob({
    required this.id,
    required this.kind,
    required this.portal,
    required this.subject,
    this.service,
    this.seed = false,
  });

  final String id;
  final _SpotJobKind kind;
  final GisPortal portal;
  final String subject;
  final CatalogService? service;
  final bool seed;
}

final class _SpotScan {
  _SpotScan({required this.key, required this.point, required this.countyName});

  final String key;
  final LatLng point;
  final String? countyName;
  final Set<String> seenIds = {};
  final List<_SpotJob> queue = [];
  final List<_SpotJob> failedJobs = [];
  final Map<String, int> portalVisits = {};
  final Map<String, SpotLayerHit> hitsById = {};
  int checked = 0;
  int failures = 0;

  void add(_SpotJob job) {
    if (!seenIds.add(job.id)) return;
    queue.add(job);
  }

  void recordHit(SpotLayerHit hit) {
    final existing = hitsById[hit.service.id];
    if (existing == null || hit.relevanceScore > existing.relevanceScore) {
      hitsById[hit.service.id] = hit;
    }
  }

  _SpotJob takeNext({bool preferSpatial = false}) {
    var bestIndex = 0;
    var bestScore = -0x3fffffff;
    for (var i = 0; i < queue.length; i++) {
      final job = queue[i];
      if (preferSpatial && job.kind == _SpotJobKind.catalogue) {
        continue;
      }
      final visits = portalVisits[job.portal.aliasKey] ?? 0;
      var score =
          civicRelevanceScore(job.subject, tier: job.portal.tier) -
          140 * math.min<int>(visits, 12);
      if (job.kind == _SpotJobKind.catalogue) {
        score += 80;
      }
      if (job.seed) {
        score += 200;
      }
      if (score > bestScore) {
        bestScore = score;
        bestIndex = i;
      }
    }
    return queue.removeAt(bestIndex);
  }
}
