import 'package:flutter/material.dart';

class AlertRule {
  final String target;
  final int minutesBefore;
  bool enabled;

  AlertRule({
    required this.target,
    required this.minutesBefore,
    this.enabled = true,
  });
}

class AlertRulesTab extends StatefulWidget {
  final String bannerMsg;

  const AlertRulesTab({super.key, required this.bannerMsg});

  @override
  State<AlertRulesTab> createState() => _AlertRulesTabState();
}

class _AlertRulesTabState extends State<AlertRulesTab> {
  final _targetCtrl = TextEditingController(text: '연신내 3호선');
  int _minutes = 5;
  bool _disasterAlert = true;

  final List<AlertRule> _rules = [
    AlertRule(target: '연신내역 (등교)', minutesBefore: 5, enabled: true),
    AlertRule(target: '불광역 (하교)', minutesBefore: 3, enabled: true),
  ];

  @override
  void dispose() {
    _targetCtrl.dispose();
    super.dispose();
  }

  void _addRule() {
    final t = _targetCtrl.text.trim();
    if (t.isEmpty) return;
    setState(() {
      _rules.insert(0, AlertRule(target: t, minutesBefore: _minutes, enabled: true));
      _targetCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: SwitchListTile(
            title: const Text('긴급재난·돌발 알림', style: TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text(widget.bannerMsg),
            value: _disasterAlert,
            onChanged: (v) => setState(() => _disasterAlert = v),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('출·도착 알림 추가', style: TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _targetCtrl,
                        decoration: const InputDecoration(
                          hintText: '역명 또는 버스번호',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    DropdownButton<int>(
                      value: _minutes,
                      items: const [2, 3, 5, 10]
                          .map((m) => DropdownMenuItem(value: m, child: Text('$m분 전')))
                          .toList(),
                      onChanged: (v) => setState(() => _minutes = v ?? 5),
                    ),
                    const SizedBox(width: 6),
                    FilledButton(onPressed: _addRule, child: const Text('추가')),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        ..._rules.map(
          (r) => Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: SwitchListTile(
              title: Text(r.target, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('도착 ${r.minutesBefore}분 전 알림'),
              value: r.enabled,
              onChanged: (v) => setState(() => r.enabled = v),
            ),
          ),
        ),
      ],
    );
  }
}
