#!/usr/bin/env bash
set -euo pipefail

mkdir -p .github/workflows android/app/src/main lib/config lib/models lib/services lib/widgets

cat <<'EOF' > .github/workflows/build-apk.yml
name: Build Android APK

on:
  push:
    branches: [ "main" ]
  workflow_dispatch:

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: "17"
      - uses: subosito/flutter-action@v2
        with:
          flutter-version: "3.27.0"
          channel: "stable"
          cache: true
      - name: Create Android platform files
        run: flutter create . --platforms=android --org com.msfs1420.transit
      - name: Inject location permission
        run: |
          python3 -c '
          p = "android/app/src/main/AndroidManifest.xml"
          s = open(p).read()
          perms = """    <uses-permission android:name="android.permission.INTERNET"/>
              <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
              <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>\n"""
          if "ACCESS_FINE_LOCATION" not in s:
              s = s.replace("<application", perms + "    <application", 1)
          s = s.replace("<application", "<application android:usesCleartextTraffic=\"true\"", 1)
          open(p, "w").write(s)
          '
      - run: flutter pub get
      - run: flutter build apk --release
      - uses: actions/upload-artifact@v4
        with:
          name: transit-tracker-kr-apk
          path: build/app/outputs/flutter-apk/app-release.apk
EOF

cat <<'EOF' > pubspec.yaml
name: transit_tracker_kr
description: Real-time Korean bus and subway tracker
publish_to: "none"
version: 0.1.0+1

environment:
  sdk: ">=3.4.0 <4.0.0"

dependencies:
  flutter:
    sdk: flutter
  http: ^1.2.2
  xml: ^6.5.0
  geolocator: ^13.0.2

dev_dependencies:
  flutter_test:
    sdk: flutter
EOF

cat <<'EOF' > lib/config/api_config.dart
class ApiConfig {
  static const String dataGoKrKey =
      'e114d30ac160defb4fc0314e32ace3531ba5647731e82e2968be9cbe09c3cd10';
  static const String seoulSubwayKey =
      '6d6f5779426d736636335252636c56';

  static const String tagoArrivalBase =
      'https://apis.data.go.kr/1613000/ArvlInfoInqireService';
  static const String tagoStopBase =
      'https://apis.data.go.kr/1613000/BusSttnInfoInqireService';
  static const String seoulBusArrivalBase =
      'http://ws.bus.go.kr/api/rest/arrive';
  static const String seoulSubwayArrivalBase =
      'http://swopenapi.seoul.go.kr/api/subway';
}
EOF

cat <<'EOF' > lib/models/transit_models.dart
class NearbyStop {
  final String id;
  final String name;
  final double distanceMeters;
  final String mode;
  final String? cityCode;

  const NearbyStop({
    required this.id,
    required this.name,
    required this.distanceMeters,
    required this.mode,
    this.cityCode,
  });
}

class TransitArrival {
  final String mode;
  final String lineOrRoute;
  final String direction;
  final int stopsRemaining;
  final int secondsRemaining;
  final String congestion;
  final bool isExpress;
  final bool isLastTrain;
  final String rawMessage;

  const TransitArrival({
    required this.mode,
    required this.lineOrRoute,
    required this.direction,
    required this.stopsRemaining,
    required this.secondsRemaining,
    required this.congestion,
    this.isExpress = false,
    this.isLastTrain = false,
    this.rawMessage = '',
  });

  DateTime estimatedArrivalTime(DateTime base) =>
      base.add(Duration(seconds: secondsRemaining));
}
EOF

cat <<'EOF' > lib/services/location_stop_service.dart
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
EOF

cat <<'EOF' > lib/services/bus_api_service.dart
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';
import '../config/api_config.dart';
import '../models/transit_models.dart';

class BusApiService {
  Future<List<TransitArrival>> fetchSeoulBusByArsId(String arsId) async {
    final cleanId = arsId.replaceAll('-', '').padLeft(5, '0');
    final uri = Uri.parse(
      '${ApiConfig.seoulBusArrivalBase}/getStationByUid'
      '?serviceKey=${ApiConfig.dataGoKrKey}&arsId=$cleanId',
    );
    final res = await http.get(uri);
    if (res.statusCode != 200) return [];

    final doc = XmlDocument.parse(utf8.decode(res.bodyBytes));
    final items = doc.findAllElements('itemList');
    final results = <TransitArrival>[];

    for (final item in items) {
      String textOf(String tag) =>
          item.findElements(tag).isEmpty ? '' : item.findElements(tag).first.innerText.trim();
      final routeNm = textOf('rtNm');
      if (routeNm.isEmpty) continue;
      final arrmsg1 = textOf('arrmsg1');
      final reride = textOf('reride_Num1');
      results.add(TransitArrival(
        mode: 'BUS',
        lineOrRoute: routeNm,
        direction: textOf('adirection').isNotEmpty ? '${textOf('adirection')} 방면' : '운행중',
        stopsRemaining: _extractStops(arrmsg1),
        secondsRemaining: int.tryParse(textOf('traTime1')) ?? 0,
        congestion: reride == '3' ? '여유' : reride == '4' ? '보통' : reride == '5' ? '혼잡' : '정보없음',
        isLastTrain: textOf('isLast1') == '1',
        rawMessage: arrmsg1,
      ));
    }
    return results;
  }

  Future<List<TransitArrival>> fetchTagoArrivals({
    required String cityCode,
    required String nodeId,
  }) async {
    final uri = Uri.parse(
      '${ApiConfig.tagoArrivalBase}/getSttnAcctoArvlPrarngeInfoList'
      '?serviceKey=${ApiConfig.dataGoKrKey}'
      '&_type=json&cityCode=$cityCode&nodeId=$nodeId&numOfRows=30&pageNo=1',
    );
    final res = await http.get(uri);
    if (res.statusCode != 200) return [];
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final items = decoded['response']?['body']?['items']?['item'];
    if (items == null) return [];
    final list = items is List ? items : [items];
    return list.map((raw) {
      final m = raw as Map<String, dynamic>;
      return TransitArrival(
        mode: 'BUS',
        lineOrRoute: (m['routeno'] ?? '').toString(),
        direction: '${m['nodenm'] ?? ''} 방면',
        stopsRemaining: int.tryParse((m['arrprevstationcnt'] ?? '0').toString()) ?? 0,
        secondsRemaining: int.tryParse((m['arrtime'] ?? '0').toString()) ?? 0,
        congestion: '정보없음',
      );
    }).toList();
  }

  int _extractStops(String msg) {
    final match = RegExp(r'\[(\d+)번째\s*전\]').firstMatch(msg);
    if (match != null) return int.tryParse(match.group(1)!) ?? 0;
    if (msg.contains('전역')) return 1;
    return 0;
  }
}
EOF

cat <<'EOF' > lib/main.dart
import 'dart:async';
import 'package:flutter/material.dart';
import 'models/transit_models.dart';
import 'services/bus_api_service.dart';
import 'services/location_stop_service.dart';

void main() => runApp(const TransitTrackerApp());

class TransitTrackerApp extends StatelessWidget {
  const TransitTrackerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '콩버스 · 콩철',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFFFFDF9),
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF7CC6FE)),
      ),
      home: const HomeScaffold(),
    );
  }
}

class HomeScaffold extends StatefulWidget {
  const HomeScaffold({super.key});

  @override
  State<HomeScaffold> createState() => _HomeScaffoldState();
}

class _HomeScaffoldState extends State<HomeScaffold> {
  final _locService = LocationStopService();
  final _busService = BusApiService();
  int _tabIndex = 0;
  bool _loading = false;
  String _statusMsg = '주변 정류장 불러오는 중...';
  List<NearbyStop> _stops = [];
  NearbyStop? _selectedStop;
  List<TransitArrival> _arrivals = [];
  DateTime _now = DateTime.now();
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _now = DateTime.now();
        _arrivals = _arrivals.map((a) => TransitArrival(
          mode: a.mode,
          lineOrRoute: a.lineOrRoute,
          direction: a.direction,
          stopsRemaining: a.stopsRemaining,
          secondsRemaining: a.secondsRemaining > 0 ? a.secondsRemaining - 1 : 0,
          congestion: a.congestion,
          isExpress: a.isExpress,
          isLastTrain: a.isLastTrain,
          rawMessage: a.rawMessage,
        )).toList();
      });
    });
    _scanNearby();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _scanNearby() async {
    setState(() { _loading = true; _statusMsg = 'GPS 위치 스캔 중...'; });
    try {
      final pos = await _locService.getCurrentPosition();
      final busStops = await _locService.fetchNearbyBusStops(pos.latitude, pos.longitude);
      setState(() {
        _stops = busStops;
        _statusMsg = busStops.isEmpty ? '주변 정류장이 없어요.' : '가까운 정류장 ${busStops.length}곳';
      });
      if (busStops.isNotEmpty) await _selectStop(busStops.first);
    } catch (e) {
      setState(() => _statusMsg = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectStop(NearbyStop stop) async {
    setState(() { _selectedStop = stop; _loading = true; });
    try {
      var list = stop.cityCode == '11'
          ? await _busService.fetchSeoulBusByArsId(stop.id)
          : <TransitArrival>[];
      if (list.isEmpty && stop.cityCode != null) {
        list = await _busService.fetchTagoArrivals(cityCode: stop.cityCode!, nodeId: stop.id);
      }
      setState(() => _arrivals = list);
    } catch (e) {
      setState(() => _statusMsg = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('콩버스 · 콩철', style: TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: const Color(0xFFFFF1F5),
        actions: [
          IconButton(onPressed: _scanNearby, icon: const Icon(Icons.my_location_rounded)),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF6D6),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Text('🚨 긴급재난·돌발 감시 슬롯 (승인 후 자동 연결)',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
          ),
          if (_tabIndex == 0) ...[
            SizedBox(
              height: 52,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                itemCount: _stops.length,
                itemBuilder: (context, idx) {
                  final s = _stops[idx];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: ChoiceChip(
                      label: Text('${s.name} (${s.distanceMeters.round()}m)'),
                      selected: _selectedStop?.id == s.id,
                      selectedColor: const Color(0xFFCDEAC0),
                      onSelected: (_) => _selectStop(s),
                    ),
                  );
                },
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _arrivals.isEmpty
                      ? Center(child: Text(_statusMsg))
                      : ListView.builder(
                          itemCount: _arrivals.length,
                          itemBuilder: (context, i) {
                            final item = _arrivals[i];
                            final eta = item.estimatedArrivalTime(_now);
                            final hh = eta.hour.toString().padLeft(2, '0');
                            final mm = eta.minute.toString().padLeft(2, '0');
                            final m = (item.secondsRemaining / 60).floor();
                            final s = item.secondsRemaining % 60;
                            return Card(
                              margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              color: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                              child: ListTile(
                                title: Text('${item.lineOrRoute}번 · ${item.direction}',
                                    style: const TextStyle(fontWeight: FontWeight.w800)),
                                subtitle: Text(
                                    '혼잡도: ${item.congestion} · ${item.stopsRemaining}정거장 전 · $hh:$mm 도착'),
                                trailing: Text(
                                  item.secondsRemaining <= 30 ? '곧 도착' : '$m분 ${s}초',
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ] else
            Expanded(
              child: Center(
                child: Text(_tabIndex == 1 ? '전국 길찾기·환승 (다음 패치)' : '백그라운드 알림 (다음 패치)'),
              ),
            ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.near_me), label: '주변'),
          NavigationDestination(icon: Icon(Icons.alt_route), label: '경로'),
          NavigationDestination(icon: Icon(Icons.notifications), label: '알림'),
        ],
      ),
    );
  }
}
EOF
echo "✅ 모든 폴더 및 코드 생성 완료!"
