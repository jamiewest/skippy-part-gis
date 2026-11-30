import 'dart:convert';

import 'package:checks/checks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:riverside_atlas/data/services/place_search_service.dart';
import 'package:riverside_atlas/domain/models/map_place_suggestion.dart';

void main() {
  group('searchLocalPlaces', () {
    test('parses valid WGS84 coordinates and resolves nearest county', () {
      final results = searchLocalPlaces('33.9806, -117.3755');
      check(results).has((it) => it.length, 'length').equals(1);
      final first = results.single;
      check(first.kind).equals(MapPlaceKind.coordinates);
      check(first.center.latitude).isCloseTo(33.9806, 0.0001);
      check(first.center.longitude).isCloseTo(-117.3755, 0.0001);
      check(first.countyId).equals('ca_riverside');
    });

    test('matches cities, counties, states, and state-qualified queries', () {
      final counties = searchLocalPlaces('Travis County, TX');
      check(
        counties.any(
          (p) =>
              p.kind == MapPlaceKind.county &&
              p.countyId == 'tx_travis' &&
              p.title == 'Travis County, TX',
        ),
      ).isTrue();

      final cities = searchLocalPlaces('Corona, CA');
      check(
        cities.any(
          (p) =>
              p.kind == MapPlaceKind.municipality &&
              p.title == 'Corona, CA' &&
              p.countyId == 'ca_riverside',
        ),
      ).isTrue();

      final states = searchLocalPlaces('CO');
      check(
        states.any((p) => p.kind == MapPlaceKind.state && p.title == 'Colorado (CO)'),
      ).isTrue();
    });

    test('skips house-number address queries and unknown text', () {
      check(searchLocalPlaces('3641')).isEmpty();
      check(searchLocalPlaces('1200 Market St')).isEmpty();
      check(searchLocalPlaces('no street')).isEmpty();
    });

    test('detects street address queries without confusing state codes or coordinates', () {
      check(looksLikeStreetAddressQuery('Market St')).isTrue();
      check(looksLikeStreetAddressQuery('120 Texas St')).isTrue();
      check(looksLikeStreetAddressQuery('Texas')).isFalse();
      check(looksLikeStreetAddressQuery('West Hartford CT')).isFalse();
      check(looksLikeStreetAddressQuery('38.627, -90.199')).isFalse();
    });
  });

  group('TigerwebPlaceSearchService', () {
    test('queries places & subdivisions with state filter and ranks preferred state first', () async {
      final queries = <Uri>[];
      final client = MockClient((request) async {
        queries.add(request.url);
        final layer = request.url.pathSegments[request.url.pathSegments.length - 2];
        if (layer == '4') {
          return http.Response(
            jsonEncode({
              'features': [
                {
                  'attributes': {
                    'GEOID': '4805000',
                    'BASENAME': 'Austin',
                    'STATE': '48',
                  },
                  'geometry': {
                    'rings': [
                      [
                        [-97.8, 30.2],
                        [-97.6, 30.2],
                        [-97.6, 30.4],
                        [-97.8, 30.4],
                        [-97.8, 30.2],
                      ],
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode(const {'features': []}), 200);
      });

      final service = TigerwebPlaceSearchService(client);
      final hits = await service.searchPlaces('Austin, TX');

      check(queries).has((it) => it.length, 'query count').equals(2);
      check(queries.first.queryParameters['where']!).contains("STATE='48'");
      check(hits).has((it) => it.length, 'length').equals(1);
      check(hits.single.title).equals('Austin, TX');
      check(hits.single.countyId).equals('tx_travis');
      check(hits.single.bounds).isNotNull();

      // House-number query never triggers a network call.
      check(await service.searchPlaces('3641')).isEmpty();
      check(queries).has((it) => it.length, 'unchanged queries').equals(2);
    });
  });
}
