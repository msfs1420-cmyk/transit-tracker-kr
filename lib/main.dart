import 'dart:async';
import 'package:flutter/material.dart';
import 'models/transit_models.dart';
import 'services/bus_api_service.dart';
import 'services/location_stop_service.dart';
import 'services/subway_api_service.dart';
import 'widgets/subway_route_diagram.dart';
import 'widgets/alert_rules_tab.dart';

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
  final _subwayService = SubwayApiService();

  int _tabIndex = 0;
  bool _loading = false;
  String _bannerMsg = '긴급재난·돌발 감시 슬롯 (승인 후 자동 연결)';
  String _emptyMsg = '불러오는 중...';

  final _searchCtrl = TextEditingController();
  List<NearbyStop> _stops = List<NearbyStop>.from(LocationStopService.fallbackStops);
  NearbyStop? _selectedStop;
  List<TransitArrival> _arrivals = [];
  DateTime _now = DateTime.now();
  Timer? _ticker;

  // 경로 탭 상태
  final _fromCtrl = TextEditingController(text: '응암');
  final _toCtrl = TextEditingController(text: '구산');
  bool _routeLoading = false;
  List<TransitArrival> _fromArrivals = [];
  List<TransitArrival> _toArrivals = [];
  String _routeNote = '출발역과 도착역의 실시간 열차 흐름을 비교합니다.';

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _now = DateTime.now();
        _arrivals = _arrivals
            .map((a) => TransitArrival(
                  mode: a.mode,
                  lineOrRoute: a.lineOrRoute,
                  direction: a.direction,
                  stopsRemaining: a.stopsRemaining,
                  secondsRemaining:
                      a.secondsRemaining > 0 ? a.secondsRemaining - 1 : 0,
                  congestion: a.congestion,
                  isExpress: a.isExpress,
                  isLastTrain: a.isLastTrain,
                  rawMessage: a.rawMessage,
                ))
            .toList();
      });
    });
    _scanNearby();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _searchCtrl.dispose();
    _fromCtrl.dispose();
    _toCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanNearby() async {
    setState(() {
      _loading = true;
      _emptyMsg = 'GPS 위치 스캔 중...';
    });
    try {
      final pos = await _locService.getCurrentPosition();
      final busStops =
          await _locService.fetchNearbyBusStops(pos.latitude, pos.longitude);
      setState(() {
        _stops = busStops.isNotEmpty
            ? busStops
            : List<NearbyStop>.from(LocationStopService.fallbackStops);
        _bannerMsg = 'GPS 주변 정류장 ${_stops.length}곳 연결됨';
      });
      await _selectStop(_stops.first);
    } catch (_) {
      setState(() {
        _stops = List<NearbyStop>.from(LocationStopService.fallbackStops);
        _bannerMsg = 'GPS 자동스캔 미승인(403) · 검색/빠른 테스트 모드';
      });
      await _selectStop(LocationStopService.fallbackStops[2]);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _searchAndSelect() async {
    final query = _searchCtrl.text.trim();
    if (query.isEmpty) return;

    final isBusId = RegExp(r'^\d{4,5}$').hasMatch(query);
    final stop = NearbyStop(
      id: query,
      name: isBusId ? '버스 $query' : '$query역(검색)',
      distanceMeters: 0,
      mode: isBusId ? 'BUS' : 'SUBWAY',
      cityCode: isBusId ? '11' : null,
    );

    setState(() {
      _stops.removeWhere((s) => s.id == stop.id && s.mode == stop.mode);
      _stops.insert(0, stop);
    });
    await _selectStop(stop);
  }

  Future<void> _selectStop(NearbyStop stop) async {
    setState(() {
      _selectedStop = stop;
      _loading = true;
      _emptyMsg = '${stop.name} 조회 중...';
    });
    try {
      List<TransitArrival> list = [];
      if (stop.mode == 'SUBWAY') {
        list = await _subwayService.fetchArrivals(stop.id);
      } else {
        if (stop.cityCode == '11') {
          list = await _busService.fetchSeoulBusByArsId(stop.id);
        }
        if (list.isEmpty && stop.cityCode != null) {
          list = await _busService.fetchTagoArrivals(
            cityCode: stop.cityCode!,
            nodeId: stop.id,
          );
        }
        if (list.isEmpty) {
          list = _busService.fallbackForStop(stop.id);
        }
      }
      setState(() {
        _arrivals = list;
        if (list.isEmpty) {
          _emptyMsg =
              '${stop.name} 도착 데이터가 비어 있어요. (역명 또는 정류장 번호 5자리를 검색해보세요)';
        }
      });
    } catch (e) {
      setState(() {
        _arrivals = [];
        _emptyMsg = '${stop.name} 조회 오류: $e';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _searchRoute() async {
    final from = _fromCtrl.text.trim();
    final to = _toCtrl.text.trim();
    if (from.isEmpty || to.isEmpty) return;

    setState(() {
      _routeLoading = true;
      _routeNote = '실시간 역 정보 조회 중...';
    });
    try {
      final fList = await _subwayService.fetchArrivals(from);
      final tList = await _subwayService.fetchArrivals(to);
      final fLines = fList.map((e) => e.lineOrRoute).toSet();
      final tLines = tList.map((e) => e.lineOrRoute).toSet();
      final common = fLines.intersection(tLines);

      setState(() {
        _fromArrivals = fList.take(4).toList();
        _toArrivals = tList.take(4).toList();
        _routeNote = common.isNotEmpty
            ? '직통 가능 노선: ${common.join(', ')}'
            : '환승/지선 확인 (출발 ${fLines.isEmpty ? '정보없음' : fLines.join(', ')} / 도착 ${tLines.isEmpty ? '정보없음' : tLines.join(', ')})';
      });
    } catch (e) {
      setState(() => _routeNote = '경로 조회 오류: $e');
    } finally {
      if (mounted) setState(() => _routeLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fromLines = _fromArrivals.map((e) => e.lineOrRoute).toSet().toList();
    final toLines = _toArrivals.map((e) => e.lineOrRoute).toSet().toList();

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
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF6D6),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              _bannerMsg,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
          if (_tabIndex == 0) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onSubmitted: (_) => _searchAndSelect(),
                      decoration: InputDecoration(
                        hintText: '역명(연신내, 응암) 또는 정류장 번호(12202)',
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _loading ? null : _searchAndSelect,
                    child: const Text('검색'),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 50,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                itemCount: _stops.length,
                itemBuilder: (context, idx) {
                  final s = _stops[idx];
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                    child: ChoiceChip(
                      label: Text(s.name),
                      selected: _selectedStop?.id == s.id && _selectedStop?.mode == s.mode,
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
                          child: Center(child: Text(_emptyMsg, textAlign: TextAlign.center)),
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
                                title: Text('${item.lineOrRoute} · ${item.direction}',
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
          ] else if (_tabIndex == 1) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _fromCtrl,
                      decoration: const InputDecoration(labelText: '출발역', isDense: true),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      final tmp = _fromCtrl.text;
                      _fromCtrl.text = _toCtrl.text;
                      _toCtrl.text = tmp;
                      _searchRoute();
                    },
                    icon: const Text('⇄', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _toCtrl,
                      decoration: const InputDecoration(labelText: '도착역', isDense: true),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _routeLoading ? null : _searchRoute,
                    child: const Text('조회'),
                  ),
                ],
              ),
            ),
            SubwayRouteDiagram(
              fromStation: _fromCtrl.text.trim(),
              toStation: _toCtrl.text.trim(),
              fromLines: fromLines,
              toLines: toLines,
              summaryText: _routeNote,
            ),
            Expanded(
              child: _routeLoading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      children: [
                        if (_fromArrivals.isNotEmpty) ...[
                          Text('${_fromCtrl.text} 실시간', style: const TextStyle(fontWeight: FontWeight.w800)),
                          ..._fromArrivals.map((e) => ListTile(
                                dense: true,
                                title: Text('${e.lineOrRoute} · ${e.direction}'),
                                subtitle: Text(e.rawMessage),
                              )),
                        ],
                        if (_toArrivals.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text('${_toCtrl.text} 실시간', style: const TextStyle(fontWeight: FontWeight.w800)),
                          ..._toArrivals.map((e) => ListTile(
                                dense: true,
                                title: Text('${e.lineOrRoute} · ${e.direction}'),
                                subtitle: Text(e.rawMessage),
                              )),
                        ],
                      ],
                    ),
            ),
          ] else
            Expanded(
              child: AlertRulesTab(bannerMsg: _bannerMsg),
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
