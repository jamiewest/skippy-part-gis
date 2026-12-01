import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/domain/models/address.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'package:riverside_atlas/domain/repositories/routing_repository.dart';

/// County address points fill gaps in the global place index. The callback
/// reads the workspace's current repository, including newly discovered data.
class CountyRouteGeocoder implements RouteGeocoder {
  CountyRouteGeocoder({
    required this.searchAddresses,
    required this.places,
    required this.stateCode,
    this.stateName = '',
  });
  final Future<List<Address>> Function(String query) searchAddresses;
  final RouteGeocoder places;
  final String stateCode;
  final String stateName;

  @override
  Future<List<RouteStop>> search(String query, {LatLng? near}) async {
    final number = _houseNumber(query);
    if (number != null &&
        query.length <= 300 &&
        parseRouteCoordinate(query) == null) {
      try {
        final parts = query.trim().split(',');
        final streetWords = parts.first.trim().split(RegExp(r'\s+'));
        final suffixIndex = streetWords.indexWhere(
          (word) => _streetSuffixes.containsKey(
            word.toLowerCase().replaceAll('.', ''),
          ),
          2,
        );
        // County searches are street prefixes; city/state belong in the
        // result check, not the street field. Keep the house number intact.
        if (suffixIndex >= 0) {
          parts.insert(1, streetWords.skip(suffixIndex + 1).join(' '));
          streetWords.removeRange(suffixIndex + 1, streetWords.length);
        }
        final street = streetWords
            .map(
              (word) =>
                  _streetSuffixes[word.toLowerCase().replaceAll('.', '')] ??
                  word,
            )
            .join(' ');
        var addresses = await searchAddresses(
          street,
        ).timeout(const Duration(seconds: 20));
        final originalStreet = streetWords.join(' ');
        if (addresses.isEmpty &&
            originalStreet.toLowerCase() != street.toLowerCase()) {
          addresses = await searchAddresses(
            originalStreet,
          ).timeout(const Duration(seconds: 20));
        }
        final matches = <RouteStop>[];
        for (final address in addresses) {
          final label = address.formatAddress(stateCode);
          // Do not substitute another house or a different locality.
          if (_houseNumber(address.fullAddress) != number ||
              !validRouteCoordinate(address.position) ||
              !parts
                  .skip(1)
                  .every(
                    (part) => _words(
                      part,
                    ).every(_words('$label $stateName').contains),
                  )) {
            continue;
          }
          matches.add(RouteStop(label, address.position));
        }
        if (matches.isNotEmpty) return matches;
      } catch (_) {
        // The independent place provider remains usable if county data fails.
      }
    }
    return places.search(query, near: near);
  }
}

const _streetSuffixes = {
  'street': 'ST',
  'st': 'ST',
  'avenue': 'AVE',
  'ave': 'AVE',
  'road': 'RD',
  'rd': 'RD',
  'drive': 'DR',
  'dr': 'DR',
  'lane': 'LN',
  'ln': 'LN',
  'court': 'CT',
  'ct': 'CT',
  'circle': 'CIR',
  'cir': 'CIR',
  'boulevard': 'BLVD',
  'blvd': 'BLVD',
  'place': 'PL',
  'pl': 'PL',
  'parkway': 'PKWY',
  'pkwy': 'PKWY',
  'terrace': 'TER',
  'ter': 'TER',
  'way': 'WAY',
};

Iterable<String> _words(String text) =>
    text.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((s) => s.isNotEmpty);

String? _houseNumber(String text) => RegExp(
  r'^\s*(\d+[a-zA-Z]?(?:-\d+[a-zA-Z]?)?)\s+(?=\S)',
).firstMatch(text)?[1]?.toLowerCase();

/// Search is submitted explicitly, not on each keystroke.
class PhotonRouteGeocoder implements RouteGeocoder {
  PhotonRouteGeocoder(this.client, {Uri? endpoint})
    : endpoint = endpoint ?? Uri.parse('https://photon.komoot.io/api/');
  final http.Client client;
  final Uri endpoint;

  @override
  Future<List<RouteStop>> search(String query, {LatLng? near}) async {
    final coordinate = parseRouteCoordinate(query);
    if (coordinate != null) return [RouteStop(query.trim(), coordinate)];
    if (query.trim().length < 3 || query.length > 300) {
      throw const RoutingException(
        'Enter an address, place, or latitude, longitude.',
      );
    }
    final headers = {
      'Accept': 'application/json',
      if (!kIsWeb) 'User-Agent': 'Atlas/1.0 (com.skippy.riversideAtlas)',
    };
    final response = await client
        .get(
          endpoint.replace(
            queryParameters: {
              ...endpoint.queryParameters,
              'q': query.trim(),
              'limit': '5',
              'lang': 'en',
              if (near != null) 'lat': '${near.latitude}',
              if (near != null) 'lon': '${near.longitude}',
            },
          ),
          headers: headers,
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw RoutingException(
        'Place search returned HTTP ${response.statusCode}.',
      );
    }
    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final number = _houseNumber(query);
      final stops = <RouteStop>[];
      for (final feature in data['features'] as List) {
        final properties = feature['properties'] as Map;
        if (number != null &&
            properties['housenumber']?.toString().trim().toLowerCase() !=
                number) {
          continue;
        }
        stops.add(_stop(feature as Map));
      }
      if (number != null && stops.isEmpty) {
        throw const RoutingException(
          'No match for that house number. Include the city or ZIP code, '
          'or pick the exact location on the map.',
        );
      }
      return stops;
    } on RoutingException {
      rethrow;
    } catch (_) {
      throw const RoutingException('Place search returned invalid locations.');
    }
  }

  RouteStop _stop(Map feature) {
    final coordinates = feature['geometry']['coordinates'] as List;
    final point = LatLng(
      (coordinates[1] as num).toDouble(),
      (coordinates[0] as num).toDouble(),
    );
    if (!validRouteCoordinate(point)) throw const FormatException();
    final p = feature['properties'] as Map;
    final street = [
      p['housenumber']?.toString(),
      p['street'] ?? (p['housenumber'] != null ? p['name'] : null),
    ].whereType<String>().join(' ');
    final label = <String>{
      if (street.isNotEmpty) street,
      if (p['name'] is String &&
          p['name'] != p['street'] &&
          p['housenumber'] == null)
        p['name'] as String,
      ...[
        p['city'],
        p['state'],
        p['postcode'],
        p['country'],
      ].whereType<String>(),
    }.join(', ');
    return RouteStop(
      label.isEmpty ? '${point.latitude}, ${point.longitude}' : label,
      point,
    );
  }
}

LatLng? parseRouteCoordinate(String text) {
  final parts = text.trim().split(',');
  if (parts.length != 2) return null;
  final lat = double.tryParse(parts[0].trim()),
      lon = double.tryParse(parts[1].trim());
  if (lat == null || lon == null) return null;
  if (!lat.isFinite || !lon.isFinite || lat.abs() > 85 || lon.abs() > 180) {
    throw const RoutingException(
      'Latitude must be between −85 and 85; longitude between −180 and 180.',
    );
  }
  return LatLng(lat, lon);
}
