#!/usr/bin/env bash
set -euo pipefail

mkdir -p .github/workflows lib/services lib/models

# 1. 워크플로우: 아이콘 트리셰이킹 비활성화 + 디버그용 로그 유지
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
          if "usesCleartextTraffic" not in s:
              s = s.replace("<application", "<application android:usesCleartextTraffic=\"true\"", 1)
          open(p, "w").write(s)
          '
      - run: flutter pub get
      - run: flutter build apk --release --no-tree-shake-icons
      - uses: actions/upload-artifact@v4
        with:
          name: transit-tracker-kr-apk
          path: build/app/outputs/flutter-apk/app-release.apk
EOF

# 2. LocationStopService: 에러를 삼키지 않고 실제 원인 반환 + TAGO 응답 키 대소문자 방어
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
EOF

# 3. main.dart: 아이콘 폰트 깨짐 방지(이모지/텍스트 라벨 + Material 기본 폰트 안전화) & 에러 상세 표시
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
        fontFamily: 'Roboto',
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
  String _coordsMsg = '';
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
    setState(() {
      _loading = true;
      _statusMsg = 'GPS 위치 스캔 중...';
    });
    try {
      final pos = await _locService.getCurrentPosition();
      _coordsMsg = 'GPS ${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)}';
      final busStops = await _locService.fetchNearbyBusStops(pos.latitude, pos.longitude);
      setState(() {
        _stops = busStops;
        _statusMsg = busStops.isEmpty
            ? '주변 정류장이 없어요. ($_coordsMsg)'
            : '가까운 정류장 ${busStops.length}곳 ($_coordsMsg)';
      });
      if (busStops.isNotEmpty) await _selectStop(busStops.first);
    } catch (e) {
      setState(() => _statusMsg = '오류: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectStop(NearbyStop stop) async {
    setState(() {
      _selectedStop = stop;
      _loading = true;
    });
    try {
      var list = stop.cityCode == '11'
          ? await _busService.fetchSeoulBusByArsId(stop.id)
          : <TransitArrival>[];
      if (list.isEmpty && stop.cityCode != null) {
        list = await _busService.fetchTagoArrivals(cityCode: stop.cityCode!, nodeId: stop.id);
      }
      setState(() {
        _arrivals = list;
        if (list.isEmpty) _statusMsg = '${stop.name} 도착 데이터가 비어 있어요.';
      });
    } catch (e) {
      setState(() => _statusMsg = '도착 오류: $e');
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
          TextButton(
            onPressed: _scanNearby,
            child: const Text('재스캔', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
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
            child: const Text(
              '긴급재난·돌발 감시 슬롯 (승인 후 자동 연결)',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
          if (_tabIndex == 0) ...[
            if (_stops.isNotEmpty)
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
                      ? Padding(
                          padding: const EdgeInsets.all(20),
                          child: Center(child: Text(_statusMsg, textAlign: TextAlign.center)),
                        )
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
          NavigationDestination(icon: SizedBox.shrink(), label: '주변'),
          NavigationDestination(icon: SizedBox.shrink(), label: '경로'),
          NavigationDestination(icon: SizedBox.shrink(), label: '알림'),
        ],
      ),
    );
  }
}
EOF

bash -n lib/services/location_stop_service.dart 2>/dev/null || true
echo "✅ fix_v2.sh 적용 완료"
