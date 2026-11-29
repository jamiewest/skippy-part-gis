/// Sorting service names into themes a person would recognise.
///
/// Twenty-six thousand county services is not a list anybody can read, and the
/// servers offer nothing to group them by: county services carry no category
/// field and their descriptions are empty more often than not. Matching
/// keywords against the service name is what is left.
///
/// This is a heuristic for ordering a long list, and it is wrong at the edges
/// — `Mesocarnivore Photo Stations` lands under aerial imagery. Never use it
/// to decide what a layer *is*.
///
/// Kept in step with `tool/gis_inventory/themes.py`, which classifies the same
/// names when the published inventory is regenerated.
library;

import 'package:flutter/foundation.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';

/// Theme names in the order a layer picker should show them.
///
/// Ordered by how often somebody looking at a parcel map wants them, not by
/// how many services match — the biggest theme statewide is habitat data.
const layerThemes = <String>[
  'parcels & assessor',
  'zoning & land use',
  'flood & water',
  'fire & hazard',
  'aerial imagery',
  'boundaries & districts',
  'addressing',
  'transportation',
  'permits & code',
  'utilities & infrastructure',
  'public safety',
  'environment & habitat',
  'recreation & parks',
  'basemap & reference',
];

const _patterns = <String, String>{
  'parcels & assessor':
      r'parcel|assessor|apn|ownership|taxrate|tax_rate|situs|subdivision|'
      r'lot|condo',
  'addressing': r'address|situs_?point|centerline|street_?name|road_?name',
  'zoning & land use':
      r'zoning|rezone|landuse|land_?use|general_?plan|specific_?plan|'
      r'overlay_?district|entitlement',
  'aerial imagery':
      r'aerial|imagery|ortho|naip|pictometry|satellite|y\d{4}|_wm$|_is$|photo',
  'flood & water':
      r'flood|fema|firm|dfirm|watershed|creek|river|hydro|levee|storm|drain|'
      r'water|well|groundwater|basin',
  'fire & hazard':
      r'fire|hazard|fhsz|burn|evacuation|seismic|fault|liquefaction|'
      r'landslide|earthquake|hazmat',
  'environment & habitat':
      r'habitat|species|wetland|vegetation|tree|agricult|williamson|soil|'
      r'conservation|open_?space|biolog|environment',
  'transportation':
      r'road|street|highway|transit|bike|trail|traffic|bridge|rail|airport|'
      r'route|pavement|sidewalk',
  'boundaries & districts':
      r'boundar|district|supervisor|city|cities|census|tract|block|precinct|'
      r'school|special_?dist|sphere|annex|municipal|jurisdiction|zip',
  'public safety':
      r'police|sheriff|crime|fire_?station|ems|ambulance|emergency|evac|911|'
      r'dispatch',
  'utilities & infrastructure':
      r'sewer|utility|utilities|electric|power|gas|broadband|fiber|telecom|'
      r'streetlight|facilit|infrastructure',
  'permits & code':
      r'permit|code_?enforce|violation|inspection|building|cannabis|license|'
      r'business',
  'recreation & parks':
      r'park|recreation|golf|campground|open_?space|'
      r'playground',
  'basemap & reference':
      r'basemap|base_?map|topo|contour|elevation|dem|lidar|hillshade|terrain|'
      r'survey|section|township|benchmark|monument|grid',
};

final _compiled = {
  for (final entry in _patterns.entries)
    entry.key: RegExp(entry.value, caseSensitive: false),
};

/// Every theme matching [name]. A service can belong to several.
List<String> themesOf(String name) {
  final subject = name.replaceAll('_', ' ');
  return [
    for (final theme in layerThemes)
      if (_compiled[theme]!.hasMatch(subject)) theme,
  ];
}

/// The single theme a service is filed under in the picker.
///
/// A service matching several themes is filed under the first in
/// [layerThemes], which is ordered by usefulness rather than by match count.
String primaryThemeOf(String name) {
  final matches = themesOf(name);
  return matches.isEmpty ? 'other' : matches.first;
}

/// Matches themes across both a service path and an optional sublayer name.
List<String> themesForLayer({String serviceName = '', String? layerName}) {
  final subject = '$serviceName ${layerName ?? ''}'.trim();
  return subject.isEmpty ? const [] : themesOf(subject);
}

/// Primary theme across both a service path and an optional sublayer name.
String primaryThemeForLayer({String serviceName = '', String? layerName}) {
  final matches = themesForLayer(
    serviceName: serviceName,
    layerName: layerName,
  );
  return matches.isEmpty ? 'other' : matches.first;
}

/// Human-readable label for a theme from [layerThemes] or `'other'`.
String displayThemeLabel(String theme) {
  if (theme == 'other' || theme.isEmpty) {
    return 'Other';
  }
  return '${theme[0].toUpperCase()}${theme.substring(1)}';
}

/// High-level civic topic grouping multiple [layerThemes] for fast discovery.
@immutable
final class DiscoveryTopic {
  /// Creates a topic filter definition.
  const DiscoveryTopic({
    required this.id,
    required this.label,
    required this.themes,
    required this.publisherHint,
  });

  /// Stable identifier passed to discovery scans and UI filter chips.
  final String id;

  /// User-facing chip label.
  final String label;

  /// Theme identifiers from [layerThemes] covered by this topic.
  final Set<String> themes;

  /// Publisher hint used to prioritize unread catalogues during topic scans.
  final RegExp publisherHint;

  /// Resolves a topic by [id], or `null` if unknown or unset.
  static DiscoveryTopic? byId(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final topic in discoveryTopics) {
      if (topic.id == id) return topic;
    }
    return null;
  }

  /// Whether any theme in [matched] belongs to this topic.
  bool matchesThemes(Iterable<String> matched) => matched.any(themes.contains);

  /// Whether a layer or service [subject] matches this topic's themes.
  bool matchesSubject(String subject) => matchesThemes(themesOf(subject));

  /// Whether a catalogue [publisher] is likely to hold layers for this topic.
  bool matchesPublisher(String publisher) => publisherHint.hasMatch(publisher);
}

/// Ordered civic topics spanning every entry in [layerThemes].
final discoveryTopics = <DiscoveryTopic>[
  DiscoveryTopic(
    id: 'parcels',
    label: 'Parcels & Zoning',
    themes: const {'parcels & assessor', 'zoning & land use', 'addressing'},
    publisherHint: RegExp(
      r'assessor|cadastr|planning|zoning|equalization',
      caseSensitive: false,
    ),
  ),
  DiscoveryTopic(
    id: 'hazards',
    label: 'Hazards & Water',
    themes: const {'flood & water', 'fire & hazard'},
    publisherHint: RegExp(
      r'\b(fema|noaa|weather|fire|cal\s*fire|water|dwr|hydro|emergency|oes|conservation|geolog|usgs)\b',
      caseSensitive: false,
    ),
  ),
  DiscoveryTopic(
    id: 'civic',
    label: 'Permits & Civic',
    themes: const {'permits & code', 'public safety', 'boundaries & districts'},
    publisherHint: RegExp(
      r'\b(census|building|permit|code|police|sheriff|school)\b',
      caseSensitive: false,
    ),
  ),
  DiscoveryTopic(
    id: 'infrastructure',
    label: 'Transit & Utilities',
    themes: const {'transportation', 'utilities & infrastructure'},
    publisherHint: RegExp(
      r'\b(caltrans|dot|transportation|transit|energy|public\s*works|utility|utilities)\b',
      caseSensitive: false,
    ),
  ),
  DiscoveryTopic(
    id: 'environment',
    label: 'Parks & Habitat',
    themes: const {'recreation & parks', 'environment & habitat'},
    publisherHint: RegExp(
      r'\b(park|nps|forest|usfs|wildlife|fish|epa|environmental|blm|land\s*management|conservancy)\b',
      caseSensitive: false,
    ),
  ),
  DiscoveryTopic(
    id: 'reference',
    label: 'Imagery & Terrain',
    themes: const {'aerial imagery', 'basemap & reference'},
    publisherHint: RegExp(
      r'\b(national\s*map|usgs|elevation|imagery|aerial|geoportal)\b',
      caseSensitive: false,
    ),
  ),
];

final _severeArtifactPattern = RegExp(
  r'(?:^|[\s/_-])(test|donotdelete|do\s*not\s*delete|scratch|staging|'
  r'deprecated|obsolete|temp|tmp|backup|bak|exportwebmap|print\s*task|'
  r'survey123)(?:$|[\s/_-])|\bform\s*\d+\b|^[0-9a-f_\-\s]{16,}$',
  caseSensitive: false,
);

final _cartographicHelperPattern = RegExp(
  r'\b(anno|annotation|labels?|leader|mask|halo|callout|grid\s*index|'
  r'tile\s*index|neatline|carto\s*line)\b',
  caseSensitive: false,
);

/// Scores a GIS folder, service, or sublayer name by civic utility.
///
/// Pass only service, folder, or layer names (never URL hostnames).
int civicRelevanceScore(
  String subject, {
  PortalTier? tier,
  bool parcelOutlineCandidate = false,
  bool hasOwnerFields = false,
  bool hasDescription = false,
}) {
  var score = 0;
  if (parcelOutlineCandidate) {
    score += 1000;
  }
  final matched = themesOf(subject);
  if (matched.isNotEmpty) {
    score += (layerThemes.length - layerThemes.indexOf(matched.first)) * 10;
  }
  final normalized = subject.replaceAll('/', ' ').replaceAll('_', ' ').trim();
  if (_severeArtifactPattern.hasMatch(normalized)) {
    score -= 300;
  } else if (_cartographicHelperPattern.hasMatch(normalized)) {
    score -= 120;
  }
  if (tier != null) {
    score += switch (tier) {
      PortalTier.city => 18,
      PortalTier.countyPortal => 15,
      PortalTier.statewide => 10,
      PortalTier.national => 8,
      PortalTier.partner => 5,
    };
  }
  if (hasOwnerFields) {
    score += 8;
  }
  if (hasDescription) {
    score += 6;
  }
  return score;
}
