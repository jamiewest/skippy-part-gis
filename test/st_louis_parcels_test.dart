import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:riverside_atlas/data/services/arcgis_service.dart';
import 'package:riverside_atlas/data/services/county_source.dart';
import 'package:riverside_atlas/domain/models/owner_query.dart';

void main() {
  for (final city in [true, false]) {
    final county = CountySources.byFips(city ? '29510' : '29189')!;
    final apn = city ? '02079011000' : '18K311064';
    final address = city ? '1200 MARKET ST' : '41 S CENTRAL AVE';
    final apnField = city ? 'ParcelId' : 'LOCATOR';
    final ownerField = city ? 'OWNERNAME' : 'OWNER_NAME';
    final attributes = {
      'OBJECTID': 21,
      apnField: apn,
      if (city) ...{
        'SITEADDR': '1200   MARKET ST ',
        'ZIP': 63103,
        'OWNERNAME2': 'PARKS DIVISION',
      } else ...{
        'PROP_ADD': address,
        'MUNICIPALITY': 'CLAYTON',
        'PROP_ZIP': '63105',
        'ACRES': 2.1,
      },
      ownerField: 'PUBLIC OWNER',
    };
    test('${county.displayName} draws and resolves its own parcels', () async {
      final client = MockClient((request) async {
        expect(
          request.url.host,
          city ? 'maps6.stlouis-mo.gov' : 'maps.stlouisco.com',
        );
        final parameters = request.method == 'POST'
            ? request.bodyFields
            : request.url.queryParameters;
        final fields = parameters['outFields']!.split(',');
        if (request.method == 'GET') {
          expect(parameters['where'], contains("$apnField = '$apn'"));
          expect(fields, contains(ownerField));
        } else {
          expect(parameters['returnGeometry'], 'true');
          expect(fields, isNot(contains(ownerField)));
        }
        return http.Response(
          jsonEncode({
            'features': [
              {
                'attributes': {for (final key in fields) key: attributes[key]},
                'geometry': {
                  'rings': [
                    [
                      [-90.2, 38.62],
                      [-90.21, 38.62],
                      [-90.21, 38.63],
                      [-90.2, 38.62],
                    ],
                  ],
                },
              },
            ],
          }),
          200,
        );
      });
      final service = ArcGisService(client, county: county);
      final parcel = (await service.fetchParcelsInBounds(county.extent)).single;
      expect(parcel.rings.single, hasLength(4));
      expect(parcel.apn, apn);
      expect(parcel.situsAddress, address);
      final point = (await service.fetchAddressesInBounds(
        county.extent,
      )).single;
      final owners = county.ownerSource!(client);
      for (final result in [
        await owners.lookupByApn(
          OwnerQuery.fromParcel(parcel, countyId: county.id),
        ),
        await owners.lookupByAddress(
          OwnerQuery.fromAddress(point, countyId: county.id),
        ),
      ]) {
        expect(
          result?.ownerName,
          city ? 'PUBLIC OWNER PARKS DIVISION' : 'PUBLIC OWNER',
        );
        expect(result?.parcelId, apn);
      }
    });
  }
}
