import 'package:flutter_test/flutter_test.dart';
import 'package:riverside_atlas/domain/models/gis_portal.dart';

GisPortal _portal(String root) => GisPortal(
  root: root,
  publisher: 'Riverside County',
  tier: PortalTier.countyPortal,
);

void main() {
  group('serverLabel', () {
    test('names ArcGIS Online hosting by what it serves', () {
      expect(
        _portal(
          'https://services1.arcgis.com/pWmBUdSlVpXStHU6/arcgis/rest/services',
        ).serverLabel,
        'ArcGIS Online',
      );
      expect(
        _portal(
          'https://tiles.arcgis.com/tiles/pWmBUdSlVpXStHU6/arcgis/rest/services',
        ).serverLabel,
        'ArcGIS Online tiles',
      );
    });

    test('names an instance other than the default one', () {
      expect(
        _portal(
          'https://gis.countyofriverside.us/arcgis_mapping/rest/services',
        ).serverLabel,
        'gis.countyofriverside.us/arcgis_mapping',
      );
      expect(
        _portal(
          'https://gis.countyofriverside.us/arcgis/rest/services',
        ).serverLabel,
        'gis.countyofriverside.us',
      );
    });
  });

  test('groups by publisher and tier, ignoring case and spacing', () {
    final county = _portal('https://a.example/arcgis/rest/services');
    const sameName = GisPortal(
      root: 'https://b.example/arcgis/rest/services',
      publisher: ' riverside county',
      tier: PortalTier.countyPortal,
    );
    const partner = GisPortal(
      root: 'https://c.example/arcgis/rest/services',
      publisher: 'Riverside County',
      tier: PortalTier.partner,
    );

    expect(PortalGroup.keyOf(county), PortalGroup.keyOf(sameName));
    expect(PortalGroup.keyOf(county), isNot(PortalGroup.keyOf(partner)));
  });
}
