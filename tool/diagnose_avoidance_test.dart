import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:riverside_atlas/domain/models/alpr_camera.dart';
import 'package:riverside_atlas/data/services/route_camera_service.dart';
import 'package:riverside_atlas/data/services/valhalla_routing_service.dart';
import 'package:riverside_atlas/domain/models/route_plan.dart';
import 'package:riverside_atlas/domain/services/route_planner.dart';

class Recording extends http.BaseClient {
  final inner = http.Client();
  Future<http.StreamedResponse> send(http.BaseRequest req) async {
    final res = await http.Response.fromStream(await inner.send(req));
    print('${req.url.host}: HTTP ${res.statusCode}');
    if (req.url.path.endsWith('interpreter') && res.statusCode == 200) {
      File('/tmp/atlas-camera-response.json').writeAsStringSync(res.body);
      final data = jsonDecode(res.body);
      print('remark: ${data['remark']}; first element: ${(data['elements'] as List).firstOrNull}');
    }
    return http.StreamedResponse(Stream.value(res.bodyBytes), res.statusCode, headers: res.headers);
  }
  void close() { inner.close(); super.close(); }
}
void main() {
 test('diagnose real camera routes', () async {
  final client=Recording(); addTearDown(client.close);
  final routing=ValhallaRoutingService(client);
  final state=jsonDecode(File('/tmp/atlas-app-route.json').readAsStringSync());
  final inventory = [for(final c in state['plan']['cameras']) AlprCamera(osmType:c['osmType'],osmId:(c['osmId'] as num).toInt(),position:LatLng(c['position']['latitude'],c['position']['longitude']),manufacturer:c['manufacturer'],direction:c['direction'])];
  final cameras=OverpassRouteCameraService(client);
  final planner=RoutePlanner(routing:routing,cameras:cameras)..rememberCameras(inventory);
  for (final run in [0]) {
   final stops=[for(final s in state['_stops']) RouteStop(s['label'],LatLng(s['position']['latitude'],s['position']['longitude']))];
   final selected=(await routing.routes(stops)).first;
   final result=await planner.refine(stops,RouteOptions(maxDetourMinutes:state['options']['maxDetourMinutes']),selected,onProgress:(p,m)=>print('$m (${p.cameras.length} cameras)'));
   for (final hit in result.routes.single.hits) { print('REMAINING ${hit.camera.sourceId} ${hit.camera.position}; distance to start ${const Distance()(hit.camera.position,selected.points.first)}; end ${const Distance()(hit.camera.position,selected.points.last)}'); }
   File('/tmp/atlas-last-plan.json').writeAsStringSync(jsonEncode({'cameras':[for(final c in result.cameras) {'type':c.osmType,'id':c.osmId,'lat':c.position.latitude,'lon':c.position.longitude,'tags':{'manufacturer':c.manufacturer,'direction':c.direction?.toString()}}], 'selected':[for(final p in selected.points)[p.latitude,p.longitude]], 'path':[for(final p in result.routes.single.path.points)[p.latitude,p.longitude]]}));
   print('RESULT: ${result.constraintsSatisfied}; ${result.routes.single.hits.length} hits; ${result.cameras.length} cameras; ${result.notices.join('\n')}');
  }
 }, timeout: const Timeout(Duration(minutes:5)));
}
