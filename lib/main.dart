import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';

void main() => runApp(const UltimateNetApp());

class UltimateNetApp extends StatelessWidget {
  const UltimateNetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'INTERNET ANALYZER ULTIMATE',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF050816),
        fontFamily: 'Cairo',
      ),
      home: const DashboardPage(),
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  bool _isChecking = false;
  Timer? _timer;
  int _tab = 0;

  // Core metrics
  String _status = 'لم يتم الفحص';
  String _connType = '-';
  String _wifiName = '-';
  String _ip = '-';
  String _localIp = '-';
  String _isp = '-';
  String _country = '-';
  String _city = '-';
  String _ping = '-';
  String _jitter = '-';
  String _packetLoss = '-';
  String _dnsTime = '-';
  String _downloadSpeed = '-';
  String _uploadSpeed = '-';
  String _deviceInfo = '-';
  String _battery = '-';

  double _downVal = 0;
  double _upVal = 0;
  double _maxDown = 0;
  double _maxUp = 0;
  double _sumDown = 0;
  double _sumUp = 0;
  int _samples = 0;
  int _score = 0;

  final List<int> _pingHist = [];
  final List<double> _downHist = [];
  final List<double> _upHist = [];
  int _pingFails = 0;
  int _pingTotal = 0;

  final Map<String, bool?> _sites = {
    'Google': null,
    'YouTube': null,
    'Facebook': null,
    'Wikipedia': null,
  };

  List<Map<String, dynamic>> _history = [];

  // DNS benchmark results
  Map<String, int?> _dnsBenchmark = {};

  @override
  void initState() {
    super.initState();
    _perm();
    _device();
    _loadHistory();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _perm() async {
    await [Permission.location, Permission.locationWhenInUse].request();
  }

  Future<void> _device() async {
    try {
      final b = Battery();
      _battery = '${await b.batteryLevel}%';
    } catch (_) {}
    try {
      final d = DeviceInfoPlugin();
      final a = await d.androidInfo;
      _deviceInfo = '${a.brand} ${a.model} • Android ${a.version.release}';
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _loadHistory() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('hist_v5');
    if (raw != null) {
      setState(() {
        _history = (jsonDecode(raw) as List)
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      });
    }
  }

  Future<void> _saveHist() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('hist_v5', jsonEncode(_history));
  }

  Future<void> _start() async {
    if (_isChecking) {
      _timer?.cancel();
      setState(() => _isChecking = false);
      _saveResult();
      return;
    }
    await _perm();
    setState(() {
      _isChecking = true;
      _status = 'جاري الفحص...';
      _maxDown = 0;
      _maxUp = 0;
      _sumDown = 0;
      _sumUp = 0;
      _samples = 0;
      _score = 0;
      _pingFails = 0;
      _pingTotal = 0;
      _pingHist.clear();
      _downHist.clear();
      _upHist.clear();
      for (var k in _sites.keys) _sites[k] = null;
    });

    await _loadNetInfo();
    _checkSites();

    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      await _tick();
    });
  }

  Future<void> _loadNetInfo() async {
    try {
      final c = await Connectivity().checkConnectivity();
      if (c.contains(ConnectivityResult.wifi)) {
        _connType = 'WiFi';
      } else if (c.contains(ConnectivityResult.mobile)) {
        _connType = 'بيانات الجوال';
      } else if (c.contains(ConnectivityResult.ethernet)) {
        _connType = 'Ethernet';
      } else {
        _connType = 'لا يوجد اتصال';
      }
    } catch (_) {}

    try {
      final ni = NetworkInfo();
      final w = await ni.getWifiName();
      _wifiName = (w != null && w.isNotEmpty && w != 'null')
          ? w.replaceAll('"', '')
          : 'يتطلب GPS + صلاحية الموقع';
      final lip = await ni.getWifiIP();
      _localIp = lip ?? '-';
    } catch (_) {}

    // IP + ISP + Country
    try {
      final r = await http
          .get(Uri.parse('https://ipapi.co/json/'))
          .timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final d = jsonDecode(r.body);
        _ip = d['ip']?.toString() ?? '-';
        _isp = d['org']?.toString() ?? '-';
        _country = d['country_name']?.toString() ?? '-';
        _city = d['city']?.toString() ?? '-';
      }
    } catch (_) {
      _ip = 'فشل الجلب';
    }

    // DNS time
    try {
      final sw = Stopwatch()..start();
      await InternetAddress.lookup('cloudflare.com')
          .timeout(const Duration(seconds: 4));
      sw.stop();
      _dnsTime = '${sw.elapsedMilliseconds} ms';
    } catch (_) {
      _dnsTime = 'فشل';
    }

    if (mounted) setState(() {});
  }

  Future<void> _checkSites() async {
    final urls = {
      'Google': 'https://www.google.com',
      'YouTube': 'https://www.youtube.com',
      'Facebook': 'https://www.facebook.com',
      'Wikipedia': 'https://www.wikipedia.org',
    };
    for (final e in urls.entries) {
      try {
        final r = await http
            .head(Uri.parse(e.value))
            .timeout(const Duration(seconds: 5));
        _sites[e.key] = r.statusCode < 400;
      } catch (_) {
        _sites[e.key] = false;
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> _tick() async {
    _pingTotal++;
    // Ping
    try {
      final sw = Stopwatch()..start();
      final res = await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 4));
      sw.stop();
      if (res.isNotEmpty) {
        _status = 'متصل بالإنترنت';
        final ms = sw.elapsedMilliseconds;
        _ping = '$ms ms';
        _pingHist.add(ms);
        if (_pingHist.length > 10) _pingHist.removeAt(0);
        if (_pingHist.length > 1) {
          double s = 0;
          for (int i = 1; i < _pingHist.length; i++) {
            s += (_pingHist[i] - _pingHist[i - 1]).abs();
          }
          _jitter = '${(s / (_pingHist.length - 1)).toStringAsFixed(1)} ms';
        }
      } else {
        _status = 'غير متصل';
        _pingFails++;
      }
    } catch (_) {
      _status = 'غير متصل';
      _pingFails++;
    }

    // Packet loss estimate (نسبة فشل الـ ping)
    if (_pingTotal > 0) {
      final loss = (_pingFails / _pingTotal) * 100;
      _packetLoss = '${loss.toStringAsFixed(1)}%';
    }

    // Download
    try {
      final sw = Stopwatch()..start();
      final r = await http
          .get(Uri.parse('https://speed.cloudflare.com/__down?bytes=500000'))
          .timeout(const Duration(seconds: 6));
      sw.stop();
      final b = r.bodyBytes.length;
      final s = sw.elapsedMilliseconds / 1000.0;
      if (s > 0) {
        final mb = (b * 8) / (s * 1000000);
        _downVal = mb;
        _downloadSpeed = '${mb.toStringAsFixed(2)} Mbps';
        if (mb > _maxDown) _maxDown = mb;
        _sumDown += mb;
        _downHist.add(mb);
        if (_downHist.length > 30) _downHist.removeAt(0);
      }
    } catch (_) {
      _downloadSpeed = 'فشل';
    }

    // Upload
    try {
      final data = List<int>.filled(300000, 65);
      final sw = Stopwatch()..start();
      await http
          .post(
            Uri.parse('https://speed.cloudflare.com/__up'),
            body: data,
            headers: {'Content-Type': 'application/octet-stream'},
          )
          .timeout(const Duration(seconds: 6));
      sw.stop();
      final s = sw.elapsedMilliseconds / 1000.0;
      if (s > 0) {
        final mb = (data.length * 8) / (s * 1000000);
        _upVal = mb;
        _uploadSpeed = '${mb.toStringAsFixed(2)} Mbps';
        if (mb > _maxUp) _maxUp = mb;
        _sumUp += mb;
        _upHist.add(mb);
        if (_upHist.length > 30) _upHist.removeAt(0);
      }
    } catch (_) {
      _uploadSpeed = 'فشل';
    }

    _samples++;
    _calcScore();
    if (mounted) setState(() {});
  }

  void _calcScore() {
    double s = 0;
    s += (_downVal.clamp(0, 50) / 50) * 35;
    s += (_upVal.clamp(0, 25) / 25) * 20;
    final pm = int.tryParse(_ping.replaceAll(' ms', '')) ?? 100;
    s += ((100 - pm.clamp(0, 100)) / 100) * 20;
    if (_status == 'متصل بالإنترنت') s += 10;
    final okSites = _sites.values.where((v) => v == true).length;
    s += (okSites / 4) * 15;
    _score = s.round();
  }

  String _aiReport() {
    if (_samples == 0) return 'ابدأ الفحص أولاً للحصول على تحليل ذكي.';
    final pm = int.tryParse(_ping.replaceAll(' ms', '')) ?? 100;
    final lines = <String>[];
    if (_downVal < 5) {
      lines.add('⚠️ سرعة التنزيل منخفضة جداً — تحقق من مزود الخدمة أو اقترب من الراوتر.');
    } else if (_downVal > 20) {
      lines.add('✅ سرعة التنزيل ممتازة للبث والألعاب.');
    } else {
      lines.add('ℹ️ سرعة التنزيل متوسطة — مناسبة للاستخدام اليومي.');
    }
    if (pm > 100) {
      lines.add('⚠️ زمن الاستجابة مرتفع — قد تلاحظ تأخيراً في الألعاب والمكالمات.');
    } else if (pm < 40) {
      lines.add('✅ زمن الاستجابة منخفض — اتصال ممتاز.');
    }
    if (_jitter != '-') {
      final j = double.tryParse(_jitter.replaceAll(' ms', '')) ?? 0;
      if (j > 30) lines.add('⚠️ تذبذب الاتصال مرتفع — الاتصال غير مستقر.');
      else if (j < 10) lines.add('✅ الاتصال مستقر جداً.');
    }
    if (_packetLoss != '-' && _packetLoss != '0.0%') {
      lines.add('⚠️ فقدان الحزم: $_packetLoss — قد يكون هناك مشكلة في الشبكة.');
    }
    if (_sites.values.where((v) => v == false).isNotEmpty) {
      lines.add('⚠️ بعض المواقع لا تفتح — قد يكون هناك حجب أو مشكلة DNS.');
    }
    lines.add('📊 التقييم العام: $_score / 100 (${_scoreLabel()}).');
    return lines.join('\n');
  }

  Color _scoreColor() {
    if (_score >= 80) return const Color(0xFF00E676);
    if (_score >= 50) return const Color(0xFFFFC107);
    if (_score > 0) return const Color(0xFFFF5252);
    return Colors.grey;
  }

  String _scoreLabel() {
    if (_score >= 80) return 'ممتاز';
    if (_score >= 50) return 'جيد';
    if (_score > 0) return 'ضعيف';
    return 'غير مفحوص';
  }

  Future<void> _saveResult() async {
    if (_score == 0) return;
    _history.insert(0, {
      'date': DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now()),
      'score': _score,
      'download': _maxDown.toStringAsFixed(2),
      'upload': _maxUp.toStringAsFixed(2),
      'ping': _ping,
      'isp': _isp,
    });
    if (_history.length > 50) _history.removeLast();
    await _saveHist();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF050816),
      body: SafeArea(
        child: IndexedStack(
          index: _tab,
          children: [
            _dashboardTab(),
            _networkTab(),
            _toolsTab(),
            _historyTab(),
          ],
        ),
      ),
      bottomNavigationBar: _bottomNav(),
    );
  }

  Widget _bottomNav() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0A1128).withOpacity(0.95),
        border: Border(top: BorderSide(color: Colors.white.withOpacity(0.08))),
      ),
      child: BottomNavigationBar(
        currentIndex: _tab,
        onTap: (i) => setState(() => _tab = i),
        backgroundColor: Colors.transparent,
        selectedItemColor: Colors.cyanAccent,
        unselectedItemColor: Colors.white38,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.dashboard), label: 'لوحة'),
          BottomNavigationBarItem(icon: Icon(Icons.wifi), label: 'الشبكة'),
          BottomNavigationBarItem(icon: Icon(Icons.build), label: 'أدوات'),
          BottomNavigationBarItem(icon: Icon(Icons.history), label: 'السجل'),
        ],
      ),
    );
  }

  Widget _dashboardTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _glass(
          Column(
            children: [
              const Text('تقييم الاتصال',
                  style: TextStyle(color: Colors.white70, fontSize: 14)),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '$_score',
                    style: TextStyle(
                      color: _scoreColor(),
                      fontSize: 72,
                      fontWeight: FontWeight.bold,
                      height: 1,
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(' / 100',
                        style: TextStyle(color: Colors.white54, fontSize: 18)),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: _scoreColor().withOpacity(0.2),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(_scoreLabel(),
                    style: TextStyle(
                        color: _scoreColor(), fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GestureDetector(
          onTap: _start,
          child: _glass(
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(_isChecking ? Icons.stop_circle : Icons.play_circle_fill,
                    color: _isChecking ? Colors.redAccent : Colors.cyanAccent,
                    size: 30),
                const SizedBox(width: 10),
                Text(_isChecking ? 'إيقاف الفحص' : 'ابدأ الفحص المباشر',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _speedGauge('تنزيل', _downVal, Colors.greenAccent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _speedGauge('رفع', _upVal, Colors.amberAccent),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _glass(
          Column(
            children: [
              const Icon(Icons.psychology, color: Colors.cyanAccent, size: 30),
              const SizedBox(height: 8),
              const Text('مساعد الشبكة الذكي',
                  style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16)),
              const SizedBox(height: 8),
              Text(_aiReport(),
                  style: const TextStyle(color: Colors.white70, height: 1.6)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _liveGraph(),
        const SizedBox(height: 12),
        _sitesCard(),
      ],
    );
  }

  Widget _speedGauge(String label, double val, Color color) {
    final maxVal = 50.0;
    final pct = (val / maxVal).clamp(0.0, 1.0);
    return _glass(
      Column(
        children: [
          SizedBox(
            width: 90,
            height: 90,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: pct,
                  strokeWidth: 8,
                  backgroundColor: Colors.white.withOpacity(0.1),
                  valueColor: AlwaysStoppedAnimation(color),
                ),
                Text('${val.toStringAsFixed(1)}',
                    style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.bold,
                        fontSize: 18)),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(label, style: const TextStyle(color: Colors.white70)),
          Text('Mbps', style: TextStyle(color: color, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _liveGraph() {
    return _glass(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('📈 الرسم البياني الحي',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          SizedBox(
            height: 110,
            child: CustomPaint(
              size: const Size(double.infinity, 110),
              painter: _GraphPainter(_downHist, _upHist),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sitesCard() {
    return _glass(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('فحص المواقع',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ..._sites.entries.map((e) {
            final ok = e.value;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    ok == null
                        ? Icons.hourglass_empty
                        : ok
                            ? Icons.check_circle
                            : Icons.cancel,
                    color: ok == null
                        ? Colors.grey
                        : ok
                            ? Colors.greenAccent
                            : Colors.redAccent,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(e.key,
                          style: const TextStyle(color: Colors.white))),
                  Text(
                    ok == null ? '-' : ok ? 'يفتح' : 'محظور',
                    style: TextStyle(
                        color: ok == null
                            ? Colors.grey
                            : ok
                                ? Colors.greenAccent
                                : Colors.redAccent,
                        fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _networkTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Network Intelligence',
            style: TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        _glass(
          Column(
            children: [
              _row(Icons.wifi, 'حالة الاتصال', _status),
              _div(),
              _row(Icons.network_check, 'نوع الاتصال', _connType),
              _div(),
              _row(Icons.wifi_tethering, 'اسم الشبكة', _wifiName),
              _div(),
              _row(Icons.language, 'IP العام', _ip),
              _div(),
              _row(Icons.lan, 'IP المحلي', _localIp),
              _div(),
              _row(Icons.business, 'ISP', _isp),
              _div(),
              _row(Icons.location_on, 'الدولة/المدينة', '$_country / $_city'),
              _div(),
              _row(Icons.dns, 'DNS Time', _dnsTime),
              _div(),
              _row(Icons.timer, 'Ping', _ping),
              _div(),
              _row(Icons.timeline, 'Jitter', _jitter),
              _div(),
              _row(Icons.signal_cellular_alt, 'Packet Loss', _packetLoss),
              _div(),
              _row(Icons.battery_full, 'البطارية', _battery),
              _div(),
              _row(Icons.smartphone, 'الجهاز', _deviceInfo),
            ],
          ),
        ),
      ],
    );
  }

  Widget _toolsTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('أدوات التشخيص',
            style: TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        _toolCard('DNS Lookup', 'فحص سجلات DNS لموقع', Icons.dns, _dnsLookup),
        _toolCard('DNS Benchmark', 'مقارنة سرعة 5 سيرفرات DNS', Icons.speed,
            _dnsBenchmarkRun),
        _toolCard('SSL Check', 'معلومات شهادة SSL', Icons.security, _sslCheck),
        _toolCard('Connectivity', 'فحص سريع للاتصال', Icons.cloud_done,
            _connectivityTest),
        if (_dnsBenchmark.isNotEmpty) ...[
          const SizedBox(height: 12),
          _glass(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('نتائج DNS Benchmark',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                ..._dnsBenchmark.entries.map((e) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Expanded(
                              child: Text(e.key,
                                  style: const TextStyle(color: Colors.white))),
                          Text(
                            e.value != null ? '${e.value} ms' : 'فشل',
                            style: TextStyle(
                              color: e.value != null
                                  ? Colors.greenAccent
                                  : Colors.redAccent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    )),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _toolCard(String title, String sub, IconData icon, Function onTap) {
    return GestureDetector(
      onTap: () => onTap(),
      child: _glass(
        Row(
          children: [
            Icon(icon, color: Colors.cyanAccent, size: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: Colors.white, fontWeight: FontWeight.bold)),
                  Text(sub,
                      style: const TextStyle(
                          color: Colors.white54, fontSize: 12)),
                ],
              ),
            ),
            const Icon(Icons.chevron_left, color: Colors.white54),
          ],
        ),
      ),
    );
  }

  Future<void> _dnsLookup() async {
    final sw = Stopwatch()..start();
    try {
      final res =
          await InternetAddress.lookup('google.com').timeout(const Duration(seconds: 5));
      sw.stop();
      final ips = res.map((e) => e.address).join('\n');
      _showDialog('DNS Lookup: google.com',
          '$ips\n\n⏱ الوقت: ${sw.elapsedMilliseconds} ms');
    } catch (e) {
      _showDialog('DNS Lookup', 'فشل: $e');
    }
  }

  Future<void> _dnsBenchmarkRun() async {
    final servers = {
      'Cloudflare (1.1.1.1)': 'https://1.1.1.1',
      'Google (8.8.8.8)': 'https://8.8.8.8',
      'Quad9 (9.9.9.9)': 'https://9.9.9.9',
      'OpenDNS': 'https://208.67.222.222',
    };
    final res = <String, int?>{};
    for (final e in servers.entries) {
      try {
        final sw = Stopwatch()..start();
        await http
            .get(Uri.parse(e.value))
            .timeout(const Duration(seconds: 4));
        sw.stop();
        res[e.key] = sw.elapsedMilliseconds;
      } catch (_) {
        res[e.key] = null;
      }
    }
    setState(() => _dnsBenchmark = res);
  }

  Future<void> _sslCheck() async {
    try {
      final client = HttpClient();
      final req = await client
          .getUrl(Uri.parse('https://www.google.com'))
          .timeout(const Duration(seconds: 8));
      final res = await req.close();
      final cert = res.certificate;
      client.close();
      if (cert != null) {
        _showDialog(
          'SSL Certificate',
          'Subject: ${cert.subject}\n'
          'Issuer: ${cert.issuer}\n'
          'Start: ${cert.startValidity}\n'
          'End: ${cert.endValidity}',
        );
      } else {
        _showDialog('SSL', 'لا توجد شهادة');
      }
    } catch (e) {
      _showDialog('SSL', 'فشل: $e');
    }
  }

  Future<void> _connectivityTest() async {
    final sw = Stopwatch()..start();
    try {
      await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 5));
      sw.stop();
      _showDialog('Connectivity',
          '✅ متصل بالإنترنت\n⏱ الاستجابة: ${sw.elapsedMilliseconds} ms');
    } catch (_) {
      _showDialog('Connectivity', '❌ غير متصل');
    }
  }

  void _showDialog(String title, String content) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF0A1128),
        title: Text(title, style: const TextStyle(color: Colors.cyanAccent)),
        content: SingleChildScrollView(
            child: Text(content, style: const TextStyle(color: Colors.white))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('حسناً'),
          ),
        ],
      ),
    );
  }

  Widget _historyTab() {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            const Text('سجل الفحوصات',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold)),
            const Spacer(),
            if (_history.isNotEmpty)
              TextButton(
                onPressed: () async {
                  _history.clear();
                  await _saveHist();
                  setState(() {});
                },
                child: const Text('مسح الكل'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (_history.isEmpty)
          _glass(const Padding(
            padding: EdgeInsets.all(20),
            child: Text('لا يوجد سجل بعد',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54)),
          ))
        else
          ..._history.map((h) {
            final sc = h['score'] ?? 0;
            final c = sc >= 80
                ? Colors.greenAccent
                : sc >= 50
                    ? Colors.amberAccent
                    : Colors.redAccent;
            return _glass(
              Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: c.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: c.withOpacity(0.5)),
                    ),
                    child: Text('$sc',
                        style: TextStyle(
                            color: c, fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            '↓ ${h['download']}  ↑ ${h['upload']} Mbps',
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold)),
                        Text('${h['date']}',
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 12)),
                        if ((h['isp'] ?? '-').toString() != '-')
                          Text('${h['isp']}',
                              style: const TextStyle(
                                  color: Colors.white38, fontSize: 11)),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _row(IconData icon, String title, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, color: Colors.cyanAccent, size: 20),
          const SizedBox(width: 10),
          Expanded(
              child: Text(title,
                  style: const TextStyle(color: Colors.white70, fontSize: 13))),
          Flexible(
            child: Text(value,
                textAlign: TextAlign.end,
                style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _div() => Divider(color: Colors.white.withOpacity(0.08), height: 1);

  Widget _glass(Widget child) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.06),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: Colors.white.withOpacity(0.15)),
          ),
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    );
  }
}

class _GraphPainter extends CustomPainter {
  final List<double> d;
  final List<double> u;
  _GraphPainter(this.d, this.u);

  @override
  void paint(Canvas canvas, Size size) {
    final maxV = [...d, ...u].fold<double>(1.0, (a, b) => a > b ? a : b);
    final pd = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    final pu = Paint()
      ..color = Colors.amberAccent
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    _line(canvas, size, d, maxV, pd);
    _line(canvas, size, u, maxV, pu);
  }

  void _line(
      Canvas c, Size size, List<double> data, double maxV, Paint paint) {
    if (data.isEmpty) return;
    final p = Path();
    final stepX = size.width / (data.length - 1 == 0 ? 1 : data.length - 1);
    for (int i = 0; i < data.length; i++) {
      final x = i * stepX;
      final y = size.height - (data[i] / maxV) * size.height;
      if (i == 0) {
        p.moveTo(x, y);
      } else {
        p.lineTo(x, y);
      }
    }
    c.drawPath(p, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
