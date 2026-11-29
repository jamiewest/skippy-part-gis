import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:riverside_atlas/data/services/arcgis_json.dart';
import 'package:riverside_atlas/domain/models/geo_bounds.dart';
import 'package:riverside_atlas/domain/models/overlay_symbology.dart';

const _halfWebMercatorWorld = 20037508.342789244;
const _geographicWkids = <int>{4326, 4269, 4267, 4152, 4759, 4310, 4617, 4979};
const _webMercatorWkids = <int>{3857, 102100, 102113, 900913};

/// Parses an ArcGIS REST `symbol` object into a renderable [OverlaySymbol].
OverlaySymbol? parseArcGisSymbol(Object? raw, {double layerOpacity = 1.0}) {
  final map = arcGisObject(raw);
  if (map.isEmpty) return null;
  final opacity = layerOpacity.clamp(0.05, 1.0).toDouble();
  final type = arcGisString(map['type']);
  switch (type) {
    case 'esriSFS':
      final style = arcGisString(map['style']);
      final rawFill = _parseColor(map['color'], opacity);
      final isHollow = style == 'esriSFSHollow' || style == 'esriSFSNull';
      Color? fillColor;
      if (!isHollow && rawFill != null) {
        if (style == 'esriSFSSolid' || style.isEmpty) {
          final alpha = rawFill.a
              .clamp(math.min(rawFill.a, 0.12), math.min(rawFill.a, 0.50))
              .toDouble();
          fillColor = rawFill.withValues(alpha: alpha);
        } else {
          final alpha = (rawFill.a * 0.35)
              .clamp(math.min(rawFill.a, 0.10), 0.45)
              .toDouble();
          fillColor = rawFill.withValues(alpha: alpha);
        }
      }
      final rawOutline = arcGisObject(map['outline']);
      Color? strokeColor;
      var strokeWidth = 0.0;
      var dashed = false;
      if (rawOutline.isEmpty) {
        if (rawFill != null) {
          strokeColor = rawFill.withValues(
            alpha: (0.85 * opacity).clamp(0.1, 1.0).toDouble(),
          );
          strokeWidth = 1.2;
        }
      } else {
        final outlineStyle = arcGisString(rawOutline['style']);
        final rawOutlineWidth = arcGisDouble(rawOutline['width'], fallback: 1.0);
        final parsedOutline = _parseColor(rawOutline['color'], opacity);
        if (outlineStyle != 'esriSLSNull' &&
            rawOutlineWidth > 0 &&
            parsedOutline != null) {
          strokeColor = parsedOutline;
          strokeWidth = rawOutlineWidth.clamp(0.6, 6.0).toDouble();
          dashed =
              outlineStyle.contains('Dash') || outlineStyle.contains('Dot');
        }
      }
      if (fillColor == null && strokeColor == null) return null;
      return OverlaySymbol(
        kind: OverlaySymbolKind.fill,
        fillColor: fillColor,
        strokeColor: strokeColor,
        strokeWidth: strokeWidth,
        dashed: dashed,
      );

    case 'esriSLS':
      final style = arcGisString(map['style']);
      final rawWidth = arcGisDouble(map['width'], fallback: 2.0);
      final color = _parseColor(map['color'], opacity);
      if (style == 'esriSLSNull' || rawWidth <= 0 || color == null) {
        return null;
      }
      return OverlaySymbol(
        kind: OverlaySymbolKind.line,
        strokeColor: color,
        strokeWidth: rawWidth.clamp(1.0, 8.0).toDouble(),
        dashed: style.contains('Dash') || style.contains('Dot'),
      );

    case 'esriSMS':
      final style = arcGisString(map['style']);
      if (style == 'esriSMSNull') return null;
      final fillColor = _parseColor(map['color'], opacity);
      final radius = (arcGisDouble(map['size'], fallback: 8.0) / 2.0)
          .clamp(3.0, 14.0)
          .toDouble();
      final rawOutline = arcGisObject(map['outline']);
      Color? strokeColor;
      var strokeWidth = 1.0;
      if (rawOutline.isNotEmpty) {
        final outlineStyle = arcGisString(rawOutline['style']);
        final rawWidth = arcGisDouble(rawOutline['width'], fallback: 1.0);
        final parsedOutline = _parseColor(rawOutline['color'], opacity);
        if (outlineStyle != 'esriSLSNull' &&
            rawWidth > 0 &&
            parsedOutline != null) {
          strokeColor = parsedOutline;
          strokeWidth = rawWidth.clamp(0.8, 3.0).toDouble();
        }
      }
      if (fillColor == null && strokeColor == null) return null;
      return OverlaySymbol(
        kind: OverlaySymbolKind.marker,
        fillColor: fillColor,
        strokeColor: strokeColor,
        strokeWidth: strokeWidth,
        pointRadius: radius,
      );

    case 'esriPMS':
      final bytes = _decodeImageBytes(map['imageData']);
      final fillColor = _parseColor(map['color'], opacity);
      if (bytes == null && fillColor == null) return null;
      final width = arcGisDouble(map['width'], fallback: 12.0);
      final height = arcGisDouble(map['height'], fallback: 12.0);
      final radius = (math.max(width, height) / 2.5)
          .clamp(4.0, 12.0)
          .toDouble();
      return OverlaySymbol(
        kind: OverlaySymbolKind.marker,
        fillColor: fillColor,
        pointRadius: radius,
        imageBytes: bytes,
      );

    default:
      return null;
  }
}

/// Parses an ArcGIS layer `drawingInfo` block (or bare renderer object).
OverlayRenderer? parseArcGisRenderer(Object? rawDrawingInfo) {
  final map = arcGisObject(rawDrawingInfo);
  if (map.isEmpty) return null;
  final Map<String, Object?> drawingInfo;
  final Map<String, Object?> renderer;
  if (map.containsKey('type')) {
    drawingInfo = const {};
    renderer = map;
  } else {
    drawingInfo = map;
    renderer = arcGisObject(drawingInfo['renderer']);
  }
  if (renderer.isEmpty) return null;

  final transparency = arcGisDouble(
    drawingInfo['transparency'],
    fallback: 0.0,
  ).clamp(0.0, 95.0);
  final layerOpacity = 1.0 - transparency / 100.0;
  final type = arcGisString(renderer['type']);

  switch (type) {
    case 'simple':
      final symbol = parseArcGisSymbol(
        renderer['symbol'],
        layerOpacity: layerOpacity,
      );
      if (symbol == null) return null;
      return SimpleOverlayRenderer(
        symbol: symbol,
        label: arcGisString(renderer['label']),
      );

    case 'uniqueValue':
      final fields = [
        for (final key in const ['field1', 'field2', 'field3'])
          if (arcGisString(renderer[key]) case final name when name.isNotEmpty)
            name,
      ];
      final rawDelimiter = renderer['fieldDelimiter'];
      final fieldDelimiter = rawDelimiter is String ? rawDelimiter : ',';
      final values = <String, OverlaySymbol>{};
      final lowerValues = <String, OverlaySymbol>{};
      final legendItems = <OverlayLegendItem>[];
      final seenLegend = <String>{};

      void addLegend(String label, OverlaySymbol symbol) {
        final key =
            '$label|${symbol.kind.name}|${symbol.badgeColor?.toARGB32() ?? 0}';
        if (label.isNotEmpty && seenLegend.add(key)) {
          legendItems.add(OverlayLegendItem(label: label, symbol: symbol));
        }
      }

      void recordRule(String val, String label, OverlaySymbol symbol) {
        if (values.length < 500) {
          values.putIfAbsent(val, () => symbol);
          lowerValues.putIfAbsent(val.toLowerCase(), () => symbol);
        }
        addLegend(label.isNotEmpty ? label : val, symbol);
      }

      if (renderer['uniqueValueInfos'] case final List<Object?> infos) {
        for (final rawInfo in infos) {
          final info = arcGisObject(rawInfo);
          if (!info.containsKey('value') || info['value'] == null) continue;
          final symbol = parseArcGisSymbol(
            info['symbol'],
            layerOpacity: layerOpacity,
          );
          if (symbol == null) continue;
          recordRule(
            info['value'].toString().trim(),
            arcGisString(info['label']),
            symbol,
          );
        }
      }

      if (renderer['uniqueValueGroups'] case final List<Object?> groups) {
        for (final rawGroup in groups) {
          final group = arcGisObject(rawGroup);
          if (group['classes'] case final List<Object?> classes) {
            for (final rawClass in classes) {
              final cls = arcGisObject(rawClass);
              final symbol = parseArcGisSymbol(
                cls['symbol'],
                layerOpacity: layerOpacity,
              );
              if (symbol == null) continue;
              final label = arcGisString(cls['label']);
              if (cls['values'] case final List<Object?> tuples) {
                for (final tuple in tuples) {
                  if (tuple is List<Object?>) {
                    final joined = [
                      for (final part in tuple) part?.toString().trim() ?? '',
                    ].join(fieldDelimiter);
                    recordRule(joined, label, symbol);
                  } else if (tuple != null) {
                    recordRule(tuple.toString().trim(), label, symbol);
                  }
                }
              }
            }
          }
        }
      }

      final useDefault = renderer['useDefaultSymbol'] != false;
      final defaultSymbol = useDefault
          ? parseArcGisSymbol(
              renderer['defaultSymbol'],
              layerOpacity: layerOpacity,
            )
          : null;
      if (defaultSymbol != null) {
        final rawDefaultLabel = arcGisString(renderer['defaultLabel']);
        addLegend(
          rawDefaultLabel.isEmpty ? 'Other' : rawDefaultLabel,
          defaultSymbol,
        );
      }
      if (values.isEmpty && defaultSymbol == null) return null;
      return UniqueValueOverlayRenderer(
        fields: fields,
        fieldDelimiter: fieldDelimiter,
        values: values,
        lowerValues: lowerValues,
        defaultSymbol: defaultSymbol,
        legendItems: legendItems,
      );

    case 'classBreaks':
      final field = arcGisString(renderer['field']);
      if (field.isEmpty) return null;
      final normType = arcGisString(renderer['normalizationType']);
      if (normType.isNotEmpty &&
          normType != 'esriNormalizeByField' &&
          normType != 'esriNormalizeByNothing') {
        return null;
      }
      final normalizationField = normType == 'esriNormalizeByField'
          ? arcGisString(renderer['normalizationField'])
          : null;
      final minValue = arcGisNullableDouble(renderer['minValue']);
      final parsedBreaks =
          <({double? min, double max, OverlaySymbol symbol, String label})>[];

      if (renderer['classBreakInfos'] case final List<Object?> rawBreaks) {
        for (final rawBreak in rawBreaks) {
          final info = arcGisObject(rawBreak);
          final max = arcGisNullableDouble(info['classMaxValue']);
          if (max == null || !max.isFinite) continue;
          final min = arcGisNullableDouble(info['classMinValue']);
          final symbol = parseArcGisSymbol(
            info['symbol'],
            layerOpacity: layerOpacity,
          );
          if (symbol == null) continue;
          parsedBreaks.add((
            min: min != null && min.isFinite ? min : null,
            max: max,
            symbol: symbol,
            label: arcGisString(info['label']),
          ));
        }
      }
      parsedBreaks.sort((a, b) => a.max.compareTo(b.max));

      final legendItems = <OverlayLegendItem>[
        for (final item in parsedBreaks)
          OverlayLegendItem(
            label: item.label.isNotEmpty
                ? item.label
                : _formatRange(item.min ?? minValue, item.max),
            symbol: item.symbol,
          ),
      ];
      final useDefault = renderer['useDefaultSymbol'] != false;
      final defaultSymbol = useDefault
          ? parseArcGisSymbol(
              renderer['defaultSymbol'],
              layerOpacity: layerOpacity,
            )
          : null;
      if (defaultSymbol != null) {
        final rawDefaultLabel = arcGisString(renderer['defaultLabel']);
        legendItems.add(
          OverlayLegendItem(
            label: rawDefaultLabel.isEmpty ? 'Other' : rawDefaultLabel,
            symbol: defaultSymbol,
          ),
        );
      }
      if (parsedBreaks.isEmpty && defaultSymbol == null) return null;
      return ClassBreaksOverlayRenderer(
        field: field,
        normalizationField:
            normalizationField != null && normalizationField.isNotEmpty
            ? normalizationField
            : null,
        minValue: minValue != null && minValue.isFinite ? minValue : null,
        breaks: [
          for (final item in parsedBreaks)
            (min: item.min, max: item.max, symbol: item.symbol),
        ],
        defaultSymbol: defaultSymbol,
        legendItems: legendItems,
      );

    default:
      return null;
  }
}

/// Parses an ArcGIS `<service>/legend?f=json` response into legend swatches.
List<OverlayLegendItem> parseArcGisLegend(
  Map<String, Object?> json, {
  int? layerId,
}) {
  final rawLayers = json['layers'];
  if (rawLayers is! List<Object?>) return const [];
  final entries = [
    for (final raw in rawLayers)
      if (raw is Map<String, Object?>)
        if (layerId == null || arcGisNullableInt(raw['layerId']) == layerId)
          raw,
  ];
  final selected = layerId != null ? entries : entries.take(12).toList();
  final multiLayer = layerId == null && selected.length > 1;
  final items = <OverlayLegendItem>[];
  final seen = <String>{};

  for (final entry in selected) {
    final layerName = arcGisString(entry['layerName']);
    final rawSwatches = entry['legend'];
    if (rawSwatches is! List<Object?>) continue;
    final swatches = rawSwatches.whereType<Map<String, Object?>>().toList();
    for (final swatch in swatches) {
      final bytes = _decodeImageBytes(swatch['imageData']);
      if (bytes == null) continue;
      var label = arcGisString(swatch['label']);
      if (label.isEmpty &&
          multiLayer &&
          swatches.length == 1 &&
          layerName.isNotEmpty) {
        label = layerName;
      }
      final key =
          '$label|${bytes.length}|${bytes.first}|${bytes[bytes.length ~/ 2]}|${bytes.last}';
      if (!seen.add(key)) continue;
      items.add(
        OverlayLegendItem(
          label: label,
          symbol: OverlaySymbol(kind: OverlaySymbolKind.image, imageBytes: bytes),
        ),
      );
      if (items.length >= 60) {
        return List.unmodifiable(items);
      }
    }
  }
  return List.unmodifiable(items);
}

/// Parses an ArcGIS `fullExtent` / `extent` object into WGS84 [GeoBounds].
GeoBounds? parseArcGisExtent(Object? raw) {
  final map = arcGisObject(raw);
  if (map.isEmpty) return null;
  final xmin = arcGisNullableDouble(map['xmin']);
  final ymin = arcGisNullableDouble(map['ymin']);
  final xmax = arcGisNullableDouble(map['xmax']);
  final ymax = arcGisNullableDouble(map['ymax']);
  if (xmin == null || ymin == null || xmax == null || ymax == null) {
    return null;
  }
  if (!xmin.isFinite || !ymin.isFinite || !xmax.isFinite || !ymax.isFinite) {
    return null;
  }
  if (xmax < xmin || ymax < ymin) return null;
  if (xmin == 0 && xmax == 0 && ymin == 0 && ymax == 0) return null;

  final sr = arcGisObject(map['spatialReference']);
  final wkid = arcGisNullableInt(sr['latestWkid']) ?? arcGisNullableInt(sr['wkid']);

  final double west;
  final double south;
  final double east;
  final double north;

  if (_webMercatorWkids.contains(wkid)) {
    west = _mercatorLon(xmin).clamp(-180.0, 180.0).toDouble();
    east = _mercatorLon(xmax).clamp(-180.0, 180.0).toDouble();
    south = _mercatorLat(ymin).clamp(-85.05112878, 85.05112878).toDouble();
    north = _mercatorLat(ymax).clamp(-85.05112878, 85.05112878).toDouble();
  } else if (_geographicWkids.contains(wkid) ||
      (wkid == null &&
          xmin >= -180 &&
          xmax <= 180 &&
          ymin >= -90 &&
          ymax <= 90)) {
    if (xmin < -180 || xmax > 180 || ymin < -90 || ymax > 90) return null;
    west = xmin;
    south = ymin;
    east = xmax;
    north = ymax;
  } else {
    return null;
  }

  if ((east - west) > 300 && (north - south) > 140) {
    return null;
  }
  return GeoBounds(west: west, south: south, east: east, north: north);
}

Color? _parseColor(Object? rawColor, double layerOpacity) {
  if (rawColor is! List<Object?> || rawColor.length < 3) return null;
  final r = arcGisNullableInt(rawColor[0]);
  final g = arcGisNullableInt(rawColor[1]);
  final b = arcGisNullableInt(rawColor[2]);
  final a = rawColor.length >= 4 ? arcGisNullableInt(rawColor[3]) : 255;
  if (r == null || g == null || b == null || a == null) return null;
  final effectiveAlpha = (a.clamp(0, 255) / 255.0) * layerOpacity;
  if (effectiveAlpha <= 0.001) return null;
  return Color.from(
    alpha: effectiveAlpha.clamp(0.0, 1.0).toDouble(),
    red: r.clamp(0, 255) / 255.0,
    green: g.clamp(0, 255) / 255.0,
    blue: b.clamp(0, 255) / 255.0,
  );
}

Uint8List? _decodeImageBytes(Object? raw) {
  if (raw is! String) return null;
  final cleaned = raw.replaceAll(RegExp(r'\s+'), '');
  if (cleaned.isEmpty || cleaned.length > 65536) return null;
  final Uint8List bytes;
  try {
    bytes = base64Decode(cleaned);
  } on FormatException {
    return null;
  }
  if (_isPng(bytes) || _isGif(bytes) || _isJpeg(bytes)) {
    return bytes;
  }
  return null;
}

bool _isPng(Uint8List b) =>
    b.length >= 8 &&
    b[0] == 0x89 &&
    b[1] == 0x50 &&
    b[2] == 0x4E &&
    b[3] == 0x47 &&
    b[4] == 0x0D &&
    b[5] == 0x0A &&
    b[6] == 0x1A &&
    b[7] == 0x0A;

bool _isGif(Uint8List b) =>
    b.length >= 6 &&
    b[0] == 0x47 &&
    b[1] == 0x49 &&
    b[2] == 0x46 &&
    b[3] == 0x38;

bool _isJpeg(Uint8List b) =>
    b.length >= 4 && b[0] == 0xFF && b[1] == 0xD8;

double _mercatorLon(double x) => (x / _halfWebMercatorWorld) * 180.0;

double _mercatorLat(double y) =>
    (math.atan(math.exp((y / _halfWebMercatorWorld) * math.pi)) *
        360.0 /
        math.pi) -
    90.0;

String _formatRange(double? min, double max) {
  String fmt(double v) => v == v.roundToDouble() ? '${v.toInt()}' : '$v';
  if (min == null) return '\u2264 ${fmt(max)}';
  return '${fmt(min)} \u2013 ${fmt(max)}';
}
