import 'package:flutter/material.dart';
import 'package:riverside_atlas/domain/models/viewport_hierarchy.dart';

/// Compact interactive `Country › State › County › City` breadcrumb pill.
class GeographyBreadcrumbBar extends StatelessWidget {
  const GeographyBreadcrumbBar({
    required this.hierarchy,
    required this.onSelectCrumb,
    super.key,
  });

  final ViewportHierarchy hierarchy;
  final ValueChanged<HierarchyCrumb> onSelectCrumb;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final crumbs = hierarchy.crumbs;
    return Material(
      key: const Key('geography-breadcrumb-bar'),
      elevation: 2,
      color: theme.colorScheme.surface.withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Tooltip(
                message: hierarchy.scope.sourcesSummary,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    hierarchy.scope.label,
                    key: const Key('geography-scope-badge'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              for (var i = 0; i < crumbs.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                _CrumbButton(
                  crumb: crumbs[i],
                  current: i == crumbs.length - 1,
                  onTap: () => onSelectCrumb(crumbs[i]),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CrumbButton extends StatelessWidget {
  const _CrumbButton({
    required this.crumb,
    required this.current,
    required this.onTap,
  });

  final HierarchyCrumb crumb;
  final bool current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      key: Key('hierarchy-crumb-${crumb.level.name}'),
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Text(
          crumb.label,
          style: theme.textTheme.labelMedium?.copyWith(
            fontWeight: current ? FontWeight.w700 : FontWeight.w500,
            color: current
                ? theme.colorScheme.onSurface
                : theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Compact chip offering to focus one city when 2+ cities overlap the view.
class CitySwitchChip extends StatelessWidget {
  const CitySwitchChip({
    required this.city,
    required this.onPressed,
    super.key,
  });

  final CityFocusOption city;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      key: Key('city-switch-chip-${city.name}'),
      avatar: const Icon(Icons.location_city, size: 18),
      label: Text('Focus ${city.name}'),
      onPressed: onPressed,
    );
  }
}
