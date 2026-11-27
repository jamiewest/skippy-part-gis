import 'package:flutter/material.dart';
import 'package:riverside_atlas/ui/features/map/view_models/active_overlay.dart';

/// Local inspection of the publisher's populated attributes for one feature.
class OverlayFeatureInspector extends StatefulWidget {
  OverlayFeatureInspector({required this.identified, required this.onClose})
    : super(key: ObjectKey(identified.feature));
  final OverlayIdentification identified;
  final VoidCallback onClose;

  @override
  State<OverlayFeatureInspector> createState() =>
      _OverlayFeatureInspectorState();
}

class _OverlayFeatureInspectorState extends State<OverlayFeatureInspector> {
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fields = widget.identified.fields;
    final query = _filter.text.trim().toLowerCase();
    final matches = fields
        .where(
          (item) =>
              item.field.toLowerCase().contains(query) ||
              item.value.toLowerCase().contains(query),
        )
        .toList();
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: Icon(
              Icons.layers_outlined,
              color: widget.identified.color,
            ),
            title: Text(
              widget.identified.title,
              style: theme.textTheme.titleSmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              query.isEmpty
                  ? '${fields.length} populated ${fields.length == 1 ? 'field' : 'fields'}'
                  : '${matches.length} of ${fields.length} fields',
            ),
            trailing: IconButton(
              icon: const Icon(Icons.close),
              tooltip: 'Dismiss',
              onPressed: widget.onClose,
            ),
          ),
          if (fields.length >= 8)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: TextField(
                controller: _filter,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Find a field or value',
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          tooltip: 'Clear field search',
                          onPressed: () => setState(_filter.clear),
                        ),
                ),
              ),
            ),
          const Divider(height: 1),
          Flexible(
            child: matches.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      fields.isEmpty
                          ? 'This feature carries no attributes.'
                          : 'No matching fields or values.',
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: matches.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 16, endIndent: 16),
                    itemBuilder: (context, index) {
                      final item = matches[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 7,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.field,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            SelectableText(
                              item.value,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
