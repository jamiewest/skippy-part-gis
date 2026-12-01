import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/route_geocoding_service.dart';
import 'package:riverside_atlas/domain/models/address.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';

void main() {
  Map<String, Object?> feature({Object? number, String? name}) => {
    'geometry': {
      'coordinates': [-117.3755, 33.9806],
    },
    'properties': {
      'housenumber': ?number,
      'street': 'Main Street',
      'name': name ?? 'Main Street',
      'city': 'Riverside',
      'state': 'California',
      'postcode': '92501',
    },
  };

  test('numbered search rejects street and wrong-house matches', () async {
    for (final number in ['123', 123]) {
      final geocoder = PhotonRouteGeocoder(
        MockClient((request) async {
          expect(request.url.queryParameters['q'], '123 Main Street');
          return http.Response(
            jsonEncode({
              'features': [
                feature(),
                feature(number: '1234'),
                feature(number: number),
              ],
            }),
            200,
          );
        }),
      );
      final result = await geocoder.search(' 123 Main Street ');
      expect(
        result.single.label,
        '123 Main Street, Riverside, California, 92501',
      );
      expect(result.single.position, const LatLng(33.9806, -117.3755));
    }
  });

  test(
    'missing house number is an actionable error, never a street stop',
    () async {
      final geocoder = PhotonRouteGeocoder(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'features': [feature()],
            }),
            200,
          ),
        ),
      );
      await expectLater(
        geocoder.search('123 Main Street'),
        throwsA(
          isA<RoutingException>().having(
            (e) => e.message,
            'message',
            contains('house number'),
          ),
        ),
      );
      expect(
        (await geocoder.search('Main Street')).single.label,
        'Main Street, Riverside, California, 92501',
      );
    },
  );

  const address = Address(
    objectId: 1,
    sourceId: 1,
    fullAddress: '123 MAIN ST',
    houseNumber: 123,
    streetName: 'MAIN',
    streetType: 'ST',
    unit: '',
    city: 'RIVERSIDE',
    zipCode: '92501',
    apn: '',
    addressType: '',
    numberOfUnits: 1,
    position: LatLng(33.9806, -117.3755),
  );

  test(
    'county records resolve a house missing from the global index',
    () async {
      final geocoder = CountyRouteGeocoder(
        searchAddresses: (query) async {
          expect(query, '123 Main ST');
          return [address];
        },
        stateCode: 'CA',
        stateName: 'California',
        places: PhotonRouteGeocoder(
          MockClient((_) async => throw StateError('not needed')),
        ),
      );
      final result = await geocoder.search('123 Main St, Riverside, CA 92501');
      expect(result.single.label, '123 MAIN ST, RIVERSIDE, CA 92501');
      expect(result.single.position, address.position);
      expect(
        (await geocoder.search(
          '123 Main Street Riverside California 92501',
        )).single.position,
        address.position,
      );
    },
  );

  test('county results cannot substitute another house or locality', () async {
    var fallbackCalls = 0;
    final geocoder = CountyRouteGeocoder(
      searchAddresses: (_) async => [address],
      stateCode: 'CA',
      stateName: 'California',
      places: PhotonRouteGeocoder(
        MockClient((_) async {
          fallbackCalls++;
          return http.Response(jsonEncode({'features': []}), 200);
        }),
      ),
    );
    for (final query in ['12 Main St', '123 Main St, Redlands']) {
      await expectLater(
        geocoder.search(query),
        throwsA(isA<RoutingException>()),
      );
    }
    expect(fallbackCalls, 2);
  });

  test('county outage still allows exact Photon address results', () async {
    final geocoder = CountyRouteGeocoder(
      searchAddresses: (_) async => throw StateError('unavailable'),
      stateCode: 'CA',
      stateName: 'California',
      places: PhotonRouteGeocoder(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'features': [feature(number: '123')],
            }),
            200,
          ),
        ),
      ),
    );
    expect(
      (await geocoder.search('123 Main Street')).single.label,
      startsWith('123 Main Street'),
    );
    expect(
      (await geocoder.search('34, -117')).single.position,
      const LatLng(34, -117),
    );
  });
}
