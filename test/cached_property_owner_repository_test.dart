import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/database/app_database.dart';
import 'package:riverside_atlas/data/repositories/gis_repository_implementations.dart';
import 'package:riverside_atlas/data/services/county_source.dart';
import 'package:riverside_atlas/data/services/property_owner_cache_store.dart';
import 'package:riverside_atlas/domain/models/owner_query.dart';
import 'package:riverside_atlas/domain/models/property_ownership.dart';
import 'package:riverside_atlas/domain/models/address.dart';
import 'package:riverside_atlas/domain/models/parcel.dart';

void main() {
  group('CachedPropertyOwnerRepository', () {
    test('reuses the saved APN record for an address and parcel', () async {
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      final county = CountySources.byFips('29510')!;
      final cache = PropertyOwnerCacheStore(database);
      final key = OwnerQuery.fromAddress(
        _address,
        countyId: county.id,
      ).cacheKey;
      final oldSource = Uri.https('retired.example', '/record');
      await cache.save(
        key,
        PropertyOwnership(
          ownerName: 'Legacy HTML name',
          parcelId: _address.apn,
          matchedAddress: '',
          sourceUri: oldSource,
          checkedAt: DateTime.now().toUtc(),
        ),
        sourceUri: oldSource,
      );
      final offlineRepository = CachedPropertyOwnerRepository(
        countyId: county.id,
        cache: cache,
        service: county.ownerSource!(
          MockClient((_) async => http.Response('unavailable', 503)),
        ),
      );
      await expectLater(
        offlineRepository.lookupAddress(_address),
        throwsStateError,
      );
      var requestCount = 0;
      final liveClient = MockClient((request) async {
        requestCount++;
        return http.Response(
          jsonEncode({
            'features': [
              {
                'attributes': {
                  'ParcelId': _address.apn,
                  'OWNERNAME': 'CITY OF ST LOUIS',
                  'SITEADDR': _address.fullAddress,
                },
              },
            ],
          }),
          200,
        );
      });
      final firstRepository = CachedPropertyOwnerRepository(
        countyId: county.id,
        service: county.ownerSource!(liveClient),
        cache: cache,
      );

      final first = await firstRepository.lookupAddress(_address);
      expect(first?.ownerName, 'CITY OF ST LOUIS');
      expect(requestCount, 1);

      final offlineClient = MockClient((_) {
        fail('A fresh saved record must not make another HTTP request.');
      });
      final reconstructedRepository = CachedPropertyOwnerRepository(
        countyId: county.id,
        service: county.ownerSource!(offlineClient),
        cache: cache,
      );
      final second = await reconstructedRepository.lookupParcel(_parcel);

      expect(second?.ownerName, 'CITY OF ST LOUIS');
      expect(second?.isSaved, isTrue);
      expect(requestCount, 1);
    });
  });
}

const _address = Address(
  objectId: 42,
  sourceId: 16055,
  fullAddress: '1200 MARKET ST',
  houseNumber: 1200,
  streetName: 'MARKET',
  streetType: 'ST',
  unit: '',
  city: 'ST LOUIS',
  zipCode: '63103',
  apn: '02079011000',
  addressType: '6',
  numberOfUnits: 1,
  position: LatLng(33.9837, -117.3723),
);

final _parcel = Parcel(
  sourceId: 1819,
  apn: '02079011000',
  situsAddress: '1200 MARKET ST',
  city: 'ST LOUIS',
  zipCode: '63103',
  landUse: 'Commercial',
  acreage: 0.18,
  rings: const [
    [
      LatLng(33.9836, -117.3724),
      LatLng(33.9838, -117.3724),
      LatLng(33.9838, -117.3722),
      LatLng(33.9836, -117.3722),
      LatLng(33.9836, -117.3724),
    ],
  ],
);
