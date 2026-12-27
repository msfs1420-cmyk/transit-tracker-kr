import 'dart:convert';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import '../config/api_config.dart';
import '../models/transit_models.dart';

class LocationStopService {
  static const List<NearbyStop> fallbackStops = [
    NearbyStop(id: '12202', name: '연신내역(빠른테스트)', distanceMeters: 120, mode: 'BUS', cityCode: '11'),
    NearbyStop(id: '12194', name: '불광역(빠른테스트)', distanceMeters: 250, mode: 'BUS', cityCode: '11'),
    NearbyStop(id: '연신내', name: '연신내역(지하철)', distanceMeters: 140, mode: 'SUBWAY', cityCode: '11'),
    NearbyStop(id: '불광', name: '불광역(지하철)', distanceMeters: 260, mode: 'SUBWAY', cityCode: '11'),
  ];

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
      '&_type=json&gpsLati=$lat&gpsLong=$lng&numOfRows=20&pageNo=1',
    );
    final res = await http.get(uri).timeout(const Duration(seconds: 12));
    if (res.statusCode == 403) {
      throw Exception('TAGO 정류장조회 403(미승인/키확인). 아래 빠른 테스트 칩을 눌러보세요.');
    }
    if (res.statusCode != 200) {
      throw Exception('TAGO HTTP ${res.statusCode}');
    }

    final body = utf8.decode(res.bodyBytes);
    if (body.trimLeft().startsWith('<')) {
      throw Exception('TAGO XML 응답(활용신청/승인 확인 필요)');
    }

    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final items = decoded['response']?['body']?['items']?['item'];
    if (items == null) return [];
    final list = items is List ? items : [items];

    return list.map((raw) {
      final m = raw as Map<String, dynamic>;
      final sLat = double.tryParse((m['gpslati'] ?? m['gpsLati'] ?? '0').toString()) ?? 0;
      final sLng = double.tryParse((m['gpslong'] ?? m['gpsLong'] ?? '0').toString()) ?? 0;
      final nodeno = (m['nodeno'] ?? '').toString();
      final cityCode = (m['citycode'] ?? '').toString();
      return NearbyStop(
        id: nodeno.isNotEmpty ? nodeno : (m['nodeid'] ?? '').toString(),
        name: (m['nodenm'] ?? '이름없음').toString(),
        distanceMeters: Geolocator.distanceBetween(lat, lng, sLat, sLng),
        mode: 'BUS',
        cityCode: cityCode.isEmpty ? null : cityCode,
      );
    }).toList()
      ..sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
  }
}
