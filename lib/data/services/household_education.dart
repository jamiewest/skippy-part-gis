import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

/// ACS B25013 combines owner- and renter-occupied households. The education
/// measure describes the householder, exactly once per occupied housing unit.
const educationServiceUrl =
    'https://services.arcgis.com/P3ePLMYs2RVChkJx/ArcGIS/rest/services/'
    'ACS_Housing_Tenure_by_Education_Level_Centroids/FeatureServer';
const educationLayerUrl = '$educationServiceUrl/2';

final class EducationTract {
  const EducationTract(
    this.geoid,
    this.name,
    this.households,
    this.margin,
    this.center,
  );
  final String geoid, name;
  final int households;
  final int? margin;
  final LatLng? center;

  Map<String, Object?> toJson() => {
    'geoid': geoid,
    'tract': name,
    'estimatedHouseholds': households,
    if (margin != null) 'marginOfError90Percent': margin,
  };
}

final class HouseholdEducation {
  const HouseholdEducation(this.countyFips, this.release, this.tracts);
  final String countyFips, release;
  final List<EducationTract> tracts;

  Map<String, Object?> toJson() => {
    'countyFips': countyFips,
    'source': educationLayerUrl,
    'release': release,
    'measure':
        "Estimated households whose householder has a bachelor's degree or higher",
    'geography': 'Census tracts',
    'order': 'Highest estimated household count first',
    'tracts': [for (final tract in tracts) tract.toJson()],
  };
}

final class HouseholdEducationService {
  const HouseholdEducationService(this.client);
  final http.Client client;

  Future<HouseholdEducation> rank(String countyFips) async {
    if (!RegExp(r'^\d{5}$').hasMatch(countyFips)) {
      throw const FormatException('A five-digit county FIPS code is required.');
    }
    const count = 'B25013_calc_numGEBAE';
    const margin = 'B25013_calc_numGEBAM';
    final query = Uri.parse('$educationLayerUrl/query').replace(
      queryParameters: {
        'f': 'json',
        'where': "GEOID LIKE '$countyFips%' AND $count >= 0",
        'orderByFields': '$count DESC,GEOID ASC',
        'resultRecordCount': '5',
        'outFields': 'GEOID,NAME,$count,$margin',
        'returnGeometry': 'true',
        'outSR': '4326',
      },
    );
    final responses = await Future.wait([
      _read(query),
      _read(
        Uri.parse('$educationServiceUrl?f=json'),
      ).catchError((Object _) => <String, dynamic>{}),
    ]);
    final features = responses.first['features'];
    if (features is! List) {
      throw const FormatException('Tract estimates unavailable.');
    }
    final release = RegExp(
      r'20\d{2}\s*[-–]\s*20\d{2}',
    ).firstMatch(responses.last['copyrightText']?.toString() ?? '')?.group(0);
    final tracts = <EducationTract>[];
    for (final feature in features.whereType<Map>()) {
      final attrs = feature['attributes'];
      if (attrs is! Map || attrs[count] is! num) continue;
      final geoid = attrs['GEOID'];
      if (geoid is! String ||
          !geoid.startsWith(countyFips) ||
          geoid.length != 11 ||
          (attrs[count] as num) < 0) {
        continue;
      }
      final geometry = feature['geometry'];
      final center =
          geometry is Map && geometry['y'] is num && geometry['x'] is num
          ? LatLng(
              (geometry['y'] as num).toDouble(),
              (geometry['x'] as num).toDouble(),
            )
          : null;
      final moe = attrs[margin];
      tracts.add(
        EducationTract(
          geoid,
          attrs['NAME'] as String? ?? geoid,
          (attrs[count] as num).toInt(),
          moe is num && moe >= 0 ? moe.toInt() : null,
          center,
        ),
      );
    }
    return HouseholdEducation(
      countyFips,
      'ACS ${release == null ? '' : '$release '}5-year estimates · B25013',
      tracts,
    );
  }

  Future<Map<String, dynamic>> _read(Uri uri) async {
    final response = await client.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw const FormatException('Census publisher unavailable.');
    }
    final body = jsonDecode(response.body);
    if (body is! Map<String, dynamic> || body.containsKey('error')) {
      throw const FormatException('Census publisher rejected the query.');
    }
    return body;
  }
}
