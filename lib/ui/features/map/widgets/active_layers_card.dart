import 'package:flutter/material.dart';
import 'package:riverside_atlas/domain/models/overlay_symbology.dart';
import 'package:riverside_atlas/ui/features/map/view_models/active_overlay.dart';
import 'package:riverside_atlas/ui/features/map/view_models/gis_map_view_model.dart';

/// What an active overlay is doing on the map, in one line.
///
/// Shown wherever active layers are listed, so every list says the same thing
/// the same way and a layer can be checked without looking at the map.
class OverlayStatusLine extends StatelessWidget {
  /// Creates a status line for [overlay].
  const OverlayStatusLine({required this.overlay, super.key});

  /// The overlay described.
  final ActiveOverlay overlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (Widget icon, Color color) = switch (overlay.status) {
      OverlayStatus.resolving || OverlayStatus.loading => (
        const SizedBox.square(
          dimension: 12,
          child: CircularProgressIndicator(strokeWidth: 1.6),
        ),
        scheme.onSurfaceVariant,
      ),
      OverlayStatus.ready => (
        Icon(Icons.check_circle, size: 14, color: overlay.swatchColor),
        scheme.onSurface,
      ),
      OverlayStatus.empty => (
        Icon(Icons.visibility_off_outlined, size: 14, color: scheme.tertiary),
        scheme.tertiary,
      ),
      OverlayStatus.failed => (
        Icon(Icons.error_outline, size: 14, color: scheme.error),
        scheme.error,
      ),
    };
    return Padding(
      key: ValueKey('overlay-status-${overlay.id}'),
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              overlay.statusLabel,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Visual swatch representing a single [OverlaySymbol] or active [ActiveOverlay].
class OverlayLegendSwatch extends StatelessWidget {
  /// Creates a swatch widget for [symbol].
  const OverlayLegendSwatch({required this.symbol, this.size = 16, super.key});

  /// Geometry/raster symbol to render.
  final OverlaySymbol symbol;

  /// Square bounding dimension in logical pixels.
  final double size;

  /// Builds a status- and symbology-aware swatch for [overlay].
  static Widget forOverlay(ActiveOverlay overlay, {double size = 16}) =>
      _ActiveOverlaySwatch(overlay: overlay, size: size);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (symbol.imageBytes case final bytes?) {
      return SizedBox.square(
        dimension: size,
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => _fallbackCircle(scheme),
        ),
      );
    }
    return switch (symbol.kind) {
      OverlaySymbolKind.fill => _buildFill(scheme),
      OverlaySymbolKind.line => _buildLine(scheme),
      OverlaySymbolKind.marker => _buildMarker(scheme),
      OverlaySymbolKind.image => _fallbackCircle(scheme),
    };
  }

  Widget _buildFill(ColorScheme scheme) {
    final fill = symbol.fillColor;
    final fillColor = fill != null && fill.a > 0
        ? fill.withValues(alpha: fill.a.clamp(0.55, 1.0))
        : Colors.transparent;
    final borderColor =
        symbol.strokeColor?.withValues(alpha: 1.0) ??
        symbol.fillColor?.withValues(alpha: 1.0) ??
        scheme.outline;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(
          color: borderColor,
          width: symbol.strokeColor == null ? 1.0 : 1.5,
        ),
      ),
    );
  }

  Widget _buildLine(ColorScheme scheme) {
    final color = symbol.strokeColor?.withValues(alpha: 1.0) ?? scheme.primary;
    final thickness = symbol.strokeWidth.clamp(2.0, 4.0).toDouble();
    return SizedBox.square(
      dimension: size,
      child: Center(
        child: symbol.dashed
            ? Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _dash(color, (size - 3) / 2, thickness),
                  _dash(color, (size - 3) / 2, thickness),
                ],
              )
            : Container(
                width: size,
                height: thickness,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(1.5),
                ),
              ),
      ),
    );
  }

  Widget _dash(Color color, double width, double height) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(1),
    ),
  );

  Widget _buildMarker(ColorScheme scheme) {
    final fill =
        symbol.fillColor?.withValues(alpha: 1.0) ??
        symbol.strokeColor?.withValues(alpha: 1.0) ??
        scheme.primary;
    final border = symbol.strokeColor?.withValues(alpha: 1.0) ?? scheme.surface;
    return Center(
      child: Container(
        width: size * 0.78,
        height: size * 0.78,
        decoration: BoxDecoration(
          color: fill,
          shape: BoxShape.circle,
          border: Border.all(color: border, width: 1.5),
        ),
      ),
    );
  }

  Widget _fallbackCircle(ColorScheme scheme) => Icon(
    Icons.circle,
    size: size * 0.75,
    color: symbol.badgeColor ?? scheme.primary,
  );
}

class _ActiveOverlaySwatch extends StatelessWidget {
  const _ActiveOverlaySwatch({required this.overlay, required this.size});

  final ActiveOverlay overlay;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (overlay.isBusy) {
      return SizedBox.square(
        dimension: size - 2,
        child: CircularProgressIndicator(
          strokeWidth: 1.8,
          color: overlay.swatchColor,
        ),
      );
    }
    if (overlay.status == OverlayStatus.failed) {
      return Icon(Icons.error_outline, size: size, color: scheme.error);
    }
    if (overlay.status == OverlayStatus.empty) {
      return Icon(
        Icons.visibility_off_outlined,
        size: size,
        color: scheme.tertiary,
      );
    }
    if (overlay.isCategorical) {
      final colors = [
        for (final item in overlay.legend) ?item.symbol.badgeColor,
      ];
      if (colors.length >= 2) {
        final cells = colors.take(4).toList();
        final cellSize = (size - 2) / 2;
        return SizedBox.square(
          dimension: size,
          child: Wrap(
            spacing: 2,
            runSpacing: 2,
            children: [
              for (final color in cells)
                Container(
                  width: cellSize,
                  height: cellSize,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(1.5),
                  ),
                ),
            ],
          ),
        );
      }
    }
    if (overlay.legend.length == 1) {
      return OverlayLegendSwatch(symbol: overlay.legend.single.symbol, size: size);
    }
    if (overlay.isImagery) {
      if (overlay.legend.isNotEmpty && overlay.legend.first.symbol.imageBytes != null) {
        return OverlayLegendSwatch(
          symbol: overlay.legend.first.symbol,
          size: size,
        );
      }
      return Icon(
        Icons.image_outlined,
        size: size,
        color: scheme.onSurfaceVariant,
      );
    }
    return Icon(Icons.circle, size: size * 0.78, color: overlay.swatchColor);
  }
}

/// Non-scrolling column rendering an overlay's legend classes.
class OverlayLegendList extends StatefulWidget {
  /// Creates a legend list displaying [items] up to [maxItems].
  const OverlayLegendList({
    required this.items,
    this.maxItems = 10,
    this.expandable = false,
    this.swatchSize = 14,
    super.key,
  });

  /// Legend entries to render.
  final List<OverlayLegendItem> items;

  /// Maximum entries shown before truncating with a summary note.
  final int maxItems;

  /// Whether the user can toggle between truncated and full lists.
  final bool expandable;

  /// Bounding box of each swatch.
  final double swatchSize;

  @override
  State<OverlayLegendList> createState() => _OverlayLegendListState();
}

class _OverlayLegendListState extends State<OverlayLegendList> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final items = widget.items;
    if (items.isEmpty) return const SizedBox.shrink();
    final visible = _expanded ? items : items.take(widget.maxItems).toList();
    final remaining = items.length - visible.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in visible)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                OverlayLegendSwatch(
                  symbol: item.symbol,
                  size: widget.swatchSize,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        if (remaining > 0)
          widget.expandable
              ? Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: InkWell(
                    onTap: () => setState(() => _expanded = true),
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        '+$remaining more ${remaining == 1 ? 'class' : 'classes'}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                )
              : Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '+$remaining more ${remaining == 1 ? 'class' : 'classes'}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
        else if (_expanded && widget.expandable && items.length > widget.maxItems)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: InkWell(
              onTap: () => setState(() => _expanded = false),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  'Show fewer classes',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// First-class active overlay tray in the desktop/tablet sidebar.
///
/// Displays overlays in top-down draw order (topmost map layer first) with
/// opacity, draw-order, zoom-to-layer, and collapsible publisher legends.
class ActiveLayersCard extends StatefulWidget {
  /// Creates an active overlays card bound to [viewModel].
  const ActiveLayersCard({
    required this.viewModel,
    this.onZoomToOverlay,
    super.key,
  });

  /// Map view model holding active overlays.
  final GisMapViewModel viewModel;

  /// Fits the map camera to the selected overlay's extent.
  final ValueChanged<ActiveOverlay>? onZoomToOverlay;

  @override
  State<ActiveLayersCard> createState() => _ActiveLayersCardState();
}

class _ActiveLayersCardState extends State<ActiveLayersCard> {
  final Set<String> _expandedLegends = {};

  @override
  Widget build(BuildContext context) {
    final viewModel = widget.viewModel;
    final active = viewModel.activeOverlays;
    if (active.isEmpty) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      key: const Key('active-layers-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    active.length == 1
                        ? '1 active layer'
                        : '${active.length} active layers',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                TextButton(
                  onPressed: viewModel.clearOverlays,
                  child: const Text('Turn all off'),
                ),
              ],
            ),
            for (
              var modelIndex = active.length - 1;
              modelIndex >= 0;
              modelIndex--
            ) ...[
              const Divider(height: 12),
              _buildOverlayRow(
                context: context,
                theme: theme,
                scheme: scheme,
                overlay: active[modelIndex],
                modelIndex: modelIndex,
                total: active.length,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOverlayRow({
    required BuildContext context,
    required ThemeData theme,
    required ColorScheme scheme,
    required ActiveOverlay overlay,
    required int modelIndex,
    required int total,
  }) {
    final legendItems = overlay.namedLegendItems;
    final hasLegend = legendItems.isNotEmpty;
    final legendOpen = hasLegend && _expandedLegends.contains(overlay.id);
    final canZoom =
        widget.onZoomToOverlay != null && overlay.usableExtent != null;

    return Column(
      key: ValueKey('active-overlay-card-${overlay.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: OverlayLegendSwatch.forOverlay(overlay, size: 16),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    overlay.service.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    overlay.service.portal.publisher,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  OverlayStatusLine(overlay: overlay),
                ],
              ),
            ),
            IconButton(
              key: ValueKey('remove-overlay-${overlay.id}'),
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              padding: EdgeInsets.zero,
              tooltip: 'Turn off',
              onPressed: () => widget.viewModel.toggleOverlay(overlay.service),
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Icon(Icons.opacity, size: 15, color: scheme.onSurfaceVariant),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2.5,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6,
                  ),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
                ),
                child: Slider(
                  value: overlay.opacity,
                  min: 0.05,
                  max: 1.0,
                  onChanged: (value) =>
                      widget.viewModel.setOverlayOpacity(overlay, value),
                ),
              ),
            ),
            SizedBox(
              width: 36,
              child: Text(
                '${(overlay.opacity * 100).round()}%',
                textAlign: TextAlign.end,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        if (hasLegend || canZoom || total > 1)
          Row(
            children: [
              if (hasLegend)
                IconButton(
                  key: ValueKey('legend-toggle-${overlay.id}'),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                  tooltip: legendOpen ? 'Hide legend' : 'Layer legend',
                  isSelected: legendOpen,
                  onPressed: () => setState(() {
                    if (!_expandedLegends.add(overlay.id)) {
                      _expandedLegends.remove(overlay.id);
                    }
                  }),
                  icon: Icon(
                    legendOpen
                        ? Icons.format_list_bulleted
                        : Icons.legend_toggle,
                    size: 18,
                  ),
                ),
              if (canZoom)
                IconButton(
                  key: ValueKey('zoom-overlay-${overlay.id}'),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                  tooltip: 'Zoom to layer',
                  onPressed: () => widget.onZoomToOverlay!(overlay),
                  icon: const Icon(Icons.center_focus_weak, size: 18),
                ),
              const Spacer(),
              if (total > 1) ...[
                IconButton(
                  key: ValueKey('move-overlay-up-${overlay.id}'),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                  tooltip: 'Draw above',
                  onPressed: modelIndex < total - 1
                      ? () => widget.viewModel.reorderOverlay(
                          modelIndex,
                          modelIndex + 1,
                        )
                      : null,
                  icon: const Icon(Icons.arrow_upward, size: 17),
                ),
                IconButton(
                  key: ValueKey('move-overlay-down-${overlay.id}'),
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 32,
                    height: 32,
                  ),
                  padding: EdgeInsets.zero,
                  tooltip: 'Draw below',
                  onPressed: modelIndex > 0
                      ? () => widget.viewModel.reorderOverlay(
                          modelIndex,
                          modelIndex - 1,
                        )
                      : null,
                  icon: const Icon(Icons.arrow_downward, size: 17),
                ),
              ],
            ],
          ),
        if (legendOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 4, 4, 2),
            child: OverlayLegendList(
              items: legendItems,
              maxItems: 12,
              expandable: true,
            ),
          ),
      ],
    );
  }
}
