import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/data/services/county_source.dart';
import 'package:riverside_atlas/domain/models/address.dart';
import 'package:riverside_atlas/domain/models/owner_query.dart';
import 'package:riverside_atlas/domain/models/parcel.dart';

void main() {
  test('reports whether a street search is possible', () {
    expect(
      OwnerQuery.fromAddress(
        _address,
        countyId: riversideCountyId,
      ).hasStreetAddress,
      isTrue,
    );
    expect(
      OwnerQuery.fromParcel(
        _parcel,
        countyId: riversideCountyId,
      ).hasStreetAddress,
      isFalse,
    );
  });
}

const _address = Address(
  objectId: 42,
  sourceId: 16055,
  fullAddress: '3641 6TH ST',
  houseNumber: 3641,
  streetName: '6TH',
  streetType: 'ST',
  unit: '',
  city: 'RIVERSIDE',
  zipCode: '92501',
  apn: '213191035',
  addressType: '6',
  numberOfUnits: 1,
  position: LatLng(33.9837, -117.3723),
);

final _parcel = _parcelWith('213191035');

Parcel _parcelWith(String apn) => Parcel(
  sourceId: 1819,
  apn: apn,
  situsAddress: '3641 6TH ST',
  city: 'RIVERSIDE',
  zipCode: '92501',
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
