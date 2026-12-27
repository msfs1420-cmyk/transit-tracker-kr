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
    final key = Uri.encodeComponent(ApiConfig.dataGoKrKey);
    final uri = Uri.parse(
      '${ApiConfig.tagoStopBase}/getCrdntPrxmtSttnList'
      '?serviceKey=$key'
      '&_type=json&gpsLati=$lat&gpsLong=$lng&numOfRows=20&pageNo=1',
    );
    final res = await http.get(uri).timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('TAGO HTTP ${res.statusCode}');
    }
    final body = utf8.decode(res.bodyBytes);
    if (body.trimLeft().startsWith('<')) {
      final errMatch = RegExp(r'<returnAuthMsg>(.*?)</returnAuthMsg>|<errMsg>(.*?)</errMsg>').firstMatch(body);
      final msg = errMatch?.group(1) ?? errMatch?.group(2) ?? 'XML 응답(키/승인 확인 필요)';
      throw Exception('API 오류: $msg');
    }

    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final header = decoded['response']?['header'];
    final code = header?['resultCode']?.toString();
    if (code != null && code != '00') {
      throw Exception('TAGO 코드 $code: ${header?['resultMsg'] ?? ''}');
    }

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
