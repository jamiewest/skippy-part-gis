import 'dart:ui';

import 'package:flutter/foundation.dart';

/// How an overlay symbol draws geometrically or as a raster swatch.
enum OverlaySymbolKind { fill, line, marker, image }

/// Visual style for a rendered map feature or legend swatch.
@immutable
final class OverlaySymbol {
  /// Creates a symbol style.
  const OverlaySymbol({
    required this.kind,
    this.fillColor,
    this.strokeColor,
    this.strokeWidth = 1.6,
    this.pointRadius = 4.5,
    this.dashed = false,
    this.imageBytes,
  });

  /// Geometry class or raster swatch represented by this symbol.
  final OverlaySymbolKind kind;

  /// Fill color for polygon interiors or marker bodies.
  final Color? fillColor;

  /// Outline or line stroke color.
  final Color? strokeColor;

  /// Outline or polyline stroke width in logical pixels.
  final double strokeWidth;

  /// Point marker radius in logical pixels.
  final double pointRadius;

  /// Whether outlines or polylines draw dashed instead of solid.
  final bool dashed;

  /// Optional decoded raster swatch bytes (from `/legend` or `esriPMS`).
  final Uint8List? imageBytes;

  /// Opaque representative color for UI badges and legend dots.
  Color? get badgeColor {
    if (fillColor case final fill? when fill.a > 0) {
      return fill.withValues(alpha: 1.0);
    }
    if (strokeColor case final stroke? when stroke.a > 0) {
      return stroke.withValues(alpha: 1.0);
    }
    return null;
  }
}

/// One labeled entry in an overlay's legend.
@immutable
final class OverlayLegendItem {
  /// Creates a legend item pairing [label] with [symbol].
  const OverlayLegendItem({required this.label, required this.symbol});

  /// Publisher-supplied label for this class, or empty when unlabeled.
  final String label;

  /// Visual swatch for this class.
  final OverlaySymbol symbol;
}

/// Publisher-defined rule mapping feature attributes to map symbols and legend
/// classes.
sealed class OverlayRenderer {
  const OverlayRenderer();

  /// Legend classes advertised by this renderer.
  List<OverlayLegendItem> get legendItems;

  /// Single representative badge color when uniform, or null for multi-class.
  Color? get primaryBadgeColor;

  /// Resolves the symbol to draw for a feature with [attributes].
  OverlaySymbol? symbolFor(Map<String, Object?> attributes);

  /// Looks up [field] in [attributes], matching exact name then case-insensitively.
  static Object? lookupAttribute(
    Map<String, Object?> attributes,
    String field,
  ) {
    if (attributes.containsKey(field)) {
      return attributes[field];
    }
    final lower = field.toLowerCase();
    for (final entry in attributes.entries) {
      if (entry.key.toLowerCase() == lower) {
        return entry.value;
      }
    }
    return null;
  }
}

/// Uniform renderer applying one symbol to every feature.
@immutable
final class SimpleOverlayRenderer extends OverlayRenderer {
  /// Creates a simple renderer with [symbol] and optional legend [label].
  const SimpleOverlayRenderer({required this.symbol, this.label = ''});

  /// Symbol applied to all features.
  final OverlaySymbol symbol;

  /// Optional publisher label for the single legend entry.
  final String label;

  @override
  List<OverlayLegendItem> get legendItems => [
    OverlayLegendItem(label: label, symbol: symbol),
  ];

  @override
  Color? get primaryBadgeColor => symbol.badgeColor;

  @override
  OverlaySymbol? symbolFor(Map<String, Object?> attributes) => symbol;
}

/// Categorical renderer mapping one or more attribute fields to distinct
/// symbols.
@immutable
final class UniqueValueOverlayRenderer extends OverlayRenderer {
  /// Creates a unique-value categorical renderer.
  UniqueValueOverlayRenderer({
    required List<String> fields,
    required this.fieldDelimiter,
    required Map<String, OverlaySymbol> values,
    required Map<String, OverlaySymbol> lowerValues,
    this.defaultSymbol,
    required List<OverlayLegendItem> legendItems,
  }) : fields = List.unmodifiable(fields),
       values = Map.unmodifiable(values),
       lowerValues = Map.unmodifiable(lowerValues),
       legendItems = List.unmodifiable(legendItems);

  /// Attribute field names evaluated in order.
  final List<String> fields;

  /// Delimiter joining multi-field tuples.
  final String fieldDelimiter;

  /// Exact value mappings.
  final Map<String, OverlaySymbol> values;

  /// Case-folded value mappings for fallback matching.
  final Map<String, OverlaySymbol> lowerValues;

  /// Fallback symbol when a feature value matches no category, or null.
  final OverlaySymbol? defaultSymbol;

  @override
  final List<OverlayLegendItem> legendItems;

  @override
  Color? get primaryBadgeColor => null;

  @override
  OverlaySymbol? symbolFor(Map<String, Object?> attributes) {
    if (fields.isEmpty) {
      return defaultSymbol;
    }
    final key = [
      for (final field in fields)
        OverlayRenderer.lookupAttribute(attributes, field)?.toString().trim() ??
            '',
    ].join(fieldDelimiter);
    return values[key] ?? lowerValues[key.toLowerCase()] ?? defaultSymbol;
  }
}

/// Quantitative renderer mapping numeric attribute ranges to symbols.
@immutable
final class ClassBreaksOverlayRenderer extends OverlayRenderer {
  /// Creates a class-breaks renderer over [field] with sorted [breaks].
  ClassBreaksOverlayRenderer({
    required this.field,
    this.normalizationField,
    this.minValue,
    required List<({double? min, double max, OverlaySymbol symbol})> breaks,
    this.defaultSymbol,
    required List<OverlayLegendItem> legendItems,
  }) : breaks = List.unmodifiable(breaks),
       legendItems = List.unmodifiable(legendItems);

  /// Numeric attribute field name.
  final String field;

  /// Optional divisor field name when normalizing by another attribute.
  final String? normalizationField;

  /// Renderer-level lower bound when individual breaks omit `classMinValue`.
  final double? minValue;

  /// Breaks ordered ascending by upper bound.
  final List<({double? min, double max, OverlaySymbol symbol})> breaks;

  /// Fallback symbol for nulls or out-of-range values, or null.
  final OverlaySymbol? defaultSymbol;

  @override
  final List<OverlayLegendItem> legendItems;

  @override
  Color? get primaryBadgeColor => null;

  @override
  OverlaySymbol? symbolFor(Map<String, Object?> attributes) {
    var value = _numericAttribute(attributes, field);
    if (value == null) {
      return defaultSymbol;
    }
    if (normalizationField case final norm? when norm.isNotEmpty) {
      final denom = _numericAttribute(attributes, norm);
      if (denom == null || denom == 0) {
        return defaultSymbol;
      }
      value = value / denom;
      if (!value.isFinite) {
        return defaultSymbol;
      }
    }
    for (final b in breaks) {
      final effectiveMin = b.min ?? minValue;
      if ((effectiveMin == null || value >= effectiveMin) && value <= b.max) {
        return b.symbol;
      }
    }
    return defaultSymbol;
  }

  static double? _numericAttribute(
    Map<String, Object?> attributes,
    String field,
  ) {
    final raw = OverlayRenderer.lookupAttribute(attributes, field);
    final parsed = switch (raw) {
      null => null,
      final num n => n.toDouble(),
      _ => double.tryParse('$raw'.trim()),
    };
    return parsed != null && parsed.isFinite ? parsed : null;
  }
}
