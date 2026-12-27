import 'dart:convert';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../models/transit_models.dart';

class LocationStopService {
  Future<Position> getCurrentPosition() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('GPS가 꺼져 있습니다.');
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      throw Exception('위치 권한을 허용해주세요.');
    }
    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    );
  }

  Future<List<NearbyStop>> fetchNearbyBusStops(double lat, double lng) async {
    final uri = Uri.parse(
      '${ApiConfig.tagoStopBase}/getCrdntPrxmtSttnList'
      '?serviceKey=${ApiConfig.dataGoKrKey}'
      '&_type=json&gpsLati=$lat&gpsLong=$lng&numOfRows=15&pageNo=1',
    );
    final res = await http.get(uri);
    if (res.statusCode != 200) return [];
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final items = decoded['response']?['body']?['items']?['item'];
    if (items == null) return [];
    final list = items is List ? items : [items];
    return list.map((raw) {
      final m = raw as Map<String, dynamic>;
      final sLat = double.tryParse((m['gpslati'] ?? '0').toString()) ?? 0;
      final sLng = double.tryParse((m['gpslong'] ?? '0').toString()) ?? 0;
      final nodeno = (m['nodeno'] ?? '').toString();
      return NearbyStop(
        id: nodeno.isNotEmpty ? nodeno : (m['nodeid'] ?? '').toString(),
        name: (m['nodenm'] ?? '이름없음').toString(),
        distanceMeters: Geolocator.distanceBetween(lat, lng, sLat, sLng),
        mode: 'BUS',
        cityCode: (m['citycode'] ?? '').toString(),
      );
    }).toList()
      ..sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
  }
}
