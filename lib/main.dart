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

void main() => runApp(const GlassNetApp());

class GlassNetApp extends StatelessWidget {
  const GlassNetApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'محلل الإنترنت الزجاجي',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0A1128),
        fontFamily: 'Cairo',
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  bool _isChecking = false;
  bool _darkMode = true;
  Timer? _timer;

  String _connectionStatus = 'لم يتم الفحص';
  String _connectionType = '-';
  String _wifiName = '-';
  String _ipAddress = '-';
  String _isp = '-';
  String _country = '-';
  String _city = '-';
  String _ping = '-';
  String _jitter = '-';
  String _downloadSpeed = '-';
  String _uploadSpeed = '-';
  String _deviceInfo = '-';
  String _battery = '-';
  String _dnsStatus = '-';

  double _downloadValue = 0;
  double _uploadValue = 0;
  double _maxDownload = 0;
  double _maxUpload = 0;
  double _sumDownload = 0;
  double _sumUpload = 0;
  int _samples = 0;
  int _score = 0;

  final List<int> _pingHistory = [];
  final List<double> _downloadHistory = [];
  final List<double> _uploadHistory = [];

  final Map<String, bool?> _siteResults = {
    'Google': null,
    'YouTube': null,
    'Facebook': null,
    'Wikipedia': null,
  };

  List<Map<String, dynamic>> _history = [];

  @override
  void initState() {
    super.initState();
    _requestPermissions();
    _loadDeviceInfo();
    _loadHistory();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _requestPermissions() async {
    await [Permission.location, Permission.locationWhenInUse].request();
  }

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('history');
    if (raw != null) {
      final list = jsonDecode(raw) as List;
      setState(() {
        _history = list.map((e) => Map<String, dynamic>.from(e)).toList();
      });
    }
  }

  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('history', jsonEncode(_history));
  }

  Future<void> _loadDeviceInfo() async {
    try {
      final battery = Battery();
      final level = await battery.batteryLevel;
      _battery = '$level%';
    } catch (_) {
      _battery = 'غير متاح';
    }

    try {
      final deviceInfo = DeviceInfoPlugin();
      final androidInfo = await deviceInfo.androidInfo;
      _deviceInfo =
          '${androidInfo.brand} ${androidInfo.model} • Android ${androidInfo.version.release}';
    } catch (_) {
      _deviceInfo = Platform.operatingSystem;
    }

    if (mounted) setState(() {});
  }

  Future<void> _startLiveCheck() async {
    if (_isChecking) {
      _timer?.cancel();
      setState(() => _isChecking = false);
      _saveCurrentResult();
      return;
    }

    await _requestPermissions();

    setState(() {
      _isChecking = true;
      _connectionStatus = 'جاري الفحص...';
      _maxDownload = 0;
      _maxUpload = 0;
      _sumDownload = 0;
      _sumUpload = 0;
      _samples = 0;
      _score = 0;
      _downloadHistory.clear();
      _uploadHistory.clear();
      _pingHistory.clear();
      for (var k in _siteResults.keys) {
        _siteResults[k] = null;
      }
    });

    await _loadBasicInfo();
    _checkSites();

    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      await _updateSpeedAndPing();
    });
  }

  Future<void> _loadBasicInfo() async {
    try {
      final connectivity = await Connectivity().checkConnectivity();
      if (connectivity.contains(ConnectivityResult.wifi)) {
        _connectionType = 'WiFi';
      } else if (connectivity.contains(ConnectivityResult.mobile)) {
        _connectionType = 'بيانات الجوال';
      } else if (connectivity.contains(ConnectivityResult.ethernet)) {
        _connectionType = 'Ethernet';
      } else {
        _connectionType = 'لا يوجد اتصال';
      }
    } catch (_) {
      _connectionType = 'غير معروف';
    }

    try {
      final info = NetworkInfo();
      final wifiName = await info.getWifiName();
      _wifiName =
          (wifiName != null && wifiName.isNotEmpty && wifiName != 'null')
              ? wifiName.replaceAll('"', '')
              : 'يتطلب GPS + صلاحية الموقع';
    } catch (_) {
      _wifiName = 'يتطلب GPS + صلاحية الموقع';
    }

    bool gotIp = false;
    final apis = [
      'https://ipapi.co/json/',
      'https://ipinfo.io/json',
    ];
    for (final url in apis) {
      if (gotIp) break;
      try {
        final res = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          if (url.contains('ipapi')) {
            _ipAddress = data['ip']?.toString() ?? '-';
            _isp = data['org']?.toString() ?? '-';
            _country = data['country_name']?.toString() ?? '-';
            _city = data['city']?.toString() ?? '-';
          } else {
            _ipAddress = data['ip']?.toString() ?? '-';
            _isp = data['org']?.toString() ?? '-';
            _country = data['country']?.toString() ?? '-';
            _city = data['city']?.toString() ?? '-';
          }
          gotIp = true;
        }
      } catch (_) {}
    }
    if (!gotIp) _ipAddress = 'فشل الجلب';

    try {
      final sw = Stopwatch()..start();
      final result =
          await InternetAddress.lookup('cloudflare.com').timeout(const Duration(seconds: 4));
      sw.stop();
      _dnsStatus = result.isNotEmpty ? 'يعمل (${sw.elapsedMilliseconds} ms)' : 'فشل';
    } catch (_) {
      _dnsStatus = 'فشل';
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
    for (final entry in urls.entries) {
      try {
        final res = await http
            .head(Uri.parse(entry.value))
            .timeout(const Duration(seconds: 5));
        _siteResults[entry.key] = res.statusCode < 400;
      } catch (_) {
        _siteResults[entry.key] = false;
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> _updateSpeedAndPing() async {
    try {
      final sw = Stopwatch()..start();
      final result =
          await InternetAddress.lookup('google.com').timeout(const Duration(seconds: 4));
      sw.stop();
      if (result.isNotEmpty) {
        _connectionStatus = 'متصل بالإنترنت';
        final ms = sw.elapsedMilliseconds;
        _ping = '$ms ms';
        _pingHistory.add(ms);
        if (_pingHistory.length > 10) _pingHistory.removeAt(0);

        if (_pingHistory.length > 1) {
          double sum = 0;
          for (int i = 1; i < _pingHistory.length; i++) {
            sum += (_pingHistory[i] - _pingHistory[i - 1]).abs();
          }
          _jitter = '${(sum / (_pingHistory.length - 1)).toStringAsFixed(1)} ms';
        }
      } else {
        _connectionStatus = 'غير متصل';
        _ping = '-';
      }
    } catch (_) {
      _connectionStatus = 'غير متصل';
      _ping = '-';
    }

    try {
      final sw = Stopwatch()..start();
      final res = await http
          .get(Uri.parse('https://speed.cloudflare.com/__down?bytes=500000'))
          .timeout(const Duration(seconds: 6));
      sw.stop();
      final bytes = res.bodyBytes.length;
      final seconds = sw.elapsedMilliseconds / 1000.0;
      if (seconds > 0) {
        final mbps = (bytes * 8) / (seconds * 1000000);
        _downloadValue = mbps;
        _downloadSpeed = '${mbps.toStringAsFixed(2)} Mbps';
        if (mbps > _maxDownload) _maxDownload = mbps;
        _sumDownload += mbps;
        _downloadHistory.add(mbps);
        if (_downloadHistory.length > 30) _downloadHistory.removeAt(0);
      }
    } catch (_) {
      _downloadSpeed = 'فشل';
    }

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
      final seconds = sw.elapsedMilliseconds / 1000.0;
      if (seconds > 0) {
        final mbps = (data.length * 8) / (seconds * 1000000);
        _uploadValue = mbps;
        _uploadSpeed = '${mbps.toStringAsFixed(2)} Mbps';
        if (mbps > _maxUpload) _maxUpload = mbps;
        _sumUpload += mbps;
        _uploadHistory.add(mbps);
        if (_uploadHistory.length > 30) _uploadHistory.removeAt(0);
      }
    } catch (_) {
      _uploadSpeed = 'فشل';
    }

    _samples++;
    _calculateScore();
    if (mounted) setState(() {});
  }

  void _calculateScore() {
    // درجة من 100
    double score = 0;
    // سرعة التنزيل (40%)
    score += (_downloadValue.clamp(0, 50) / 50) * 40;
    // سرعة الرفع (20%)
    score += (_uploadValue.clamp(0, 25) / 25) * 20;
    // Ping (20%) - كل ما قل أحسن
    final pingMs = int.tryParse(_ping.replaceAll(' ms', '')) ?? 100;
    score += ((100 - pingMs.clamp(0, 100)) / 100) * 20;
    // الاتصال (10%)
    if (_connectionStatus == 'متصل بالإنترنت') score += 10;
    // المواقع (10%)
    final sitesCount = _siteResults.values.where((v) => v == true).length;
    score += (sitesCount / 4) * 10;

    _score = score.round();
  }

  Future<void> _saveCurrentResult() async {
    if (_score == 0) return;
    final now = DateTime.now();
    _history.insert(0, {
      'date': DateFormat('yyyy-MM-dd HH:mm').format(now),
      'score': _score,
      'download': _maxDownload.toStringAsFixed(2),
      'upload': _maxUpload.toStringAsFixed(2),
      'ping': _ping,
      'isp': _isp,
    });
    if (_history.length > 50) _history.removeLast();
    await _saveHistory();
    if (mounted) setState(() {});
  }

  Color _scoreColor() {
    if (_score >= 80) return const Color(0xFF00E676);
    if (_score >= 50) return const Color(0xFFFFC107);
    return const Color(0xFFFF5252);
  }

  String _scoreLabel() {
    if (_score >= 80) return 'ممتاز';
    if (_score >= 50) return 'جيد';
    if (_score > 0) return 'ضعيف';
    return 'غير مفحوص';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF0A1128),
              Color(0xFF1B2A4E),
              Color(0xFF0A1128),
            ],
          ),
        ),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _buildHeader(),
              const SizedBox(height: 16),
              _buildScoreCard(),
              const SizedBox(height: 16),
              _buildStartButton(),
              const SizedBox(height: 16),
              _buildSpeedMeters(),
              const SizedBox(height: 16),
              _buildInfoGrid(),
              const SizedBox(height: 16),
              _buildSitesCard(),
              const SizedBox(height: 16),
              _buildStatsCard(),
              const SizedBox(height: 16),
              _buildHistoryCard(),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        const Icon(Icons.wifi_tethering, color: Colors.cyanAccent, size: 32),
        const SizedBox(width: 10),
        const Expanded(
          child: Text(
            'محلل الإنترنت الزجاجي',
            style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        IconButton(
          icon: Icon(_darkMode ? Icons.dark_mode : Icons.light_mode, color: Colors.white),
          onPressed: () => setState(() => _darkMode = !_darkMode),
        ),
      ],
    );
  }

  Widget _glassCard({required Widget child, EdgeInsets? padding}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.08),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: Colors.white.withOpacity(0.18),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.25),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          padding: padding ?? const EdgeInsets.all(16),
          child: child,
        ),
      ),
    );
  }

  Widget _buildScoreCard() {
    final color = _scoreColor();
    return _glassCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          const Text(
            'تقييم الاتصال العام',
            style: TextStyle(color: Colors.white70, fontSize: 14),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '$_score',
                style: TextStyle(
                  color: color,
                  fontSize: 72,
                  fontWeight: FontWeight.bold,
                  height: 1,
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  ' / 100',
                  style: TextStyle(color: Colors.white54, fontSize: 20),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: color.withOpacity(0.2),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: color.withOpacity(0.5)),
            ),
            child: Text(
              _scoreLabel(),
              style: TextStyle(color: color, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStartButton() {
    return GestureDetector(
      onTap: _startLiveCheck,
      child: _glassCard(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 24),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              _isChecking ? Icons.stop_circle : Icons.play_circle_fill,
              color: _isChecking ? Colors.redAccent : Colors.cyanAccent,
              size: 32,
            ),
            const SizedBox(width: 10),
            Text(
              _isChecking ? 'إيقاف الفحص' : 'ابدأ الفحص المباشر',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSpeedMeters() {
    return Row(
      children: [
        Expanded(
          child: _glassCard(
            child: Column(
              children: [
                const Icon(Icons.download, color: Colors.greenAccent, size: 32),
                const SizedBox(height: 8),
                const Text('تنزيل', style: TextStyle(color: Colors.white70)),
                const SizedBox(height: 4),
                Text(
                  _downloadSpeed,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _glassCard(
            child: Column(
              children: [
                const Icon(Icons.upload, color: Colors.amberAccent, size: 32),
                const SizedBox(height: 8),
                const Text('رفع', style: TextStyle(color: Colors.white70)),
                const SizedBox(height: 4),
                Text(
                  _uploadSpeed,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInfoGrid() {
    return _glassCard(
      child: Column(
        children: [
          _infoRow(Icons.wifi, 'حالة الاتصال', _connectionStatus),
          _divider(),
          _infoRow(Icons.network_check, 'نوع الاتصال', _connectionType),
          _divider(),
          _infoRow(Icons.wifi_tethering, 'اسم الشبكة', _wifiName),
          _divider(),
          _infoRow(Icons.language, 'عنوان IP', _ipAddress),
          _divider(),
          _infoRow(Icons.business, 'مزود الخدمة', _isp),
          _divider(),
          _infoRow(Icons.location_on, 'الدولة / المدينة', '$_country / $_city'),
          _divider(),
          _infoRow(Icons.timer, 'Ping', _ping),
          _divider(),
          _infoRow(Icons.timeline, 'Jitter', _jitter),
          _divider(),
          _infoRow(Icons.dns, 'DNS', _dnsStatus),
          _divider(),
          _infoRow(Icons.battery_full, 'البطارية', _battery),
          _divider(),
          _infoRow(Icons.smartphone, 'الجهاز', _deviceInfo),
        ],
      ),
    );
  }

  Widget _infoRow(IconData icon, String title, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, color: Colors.cyanAccent, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _divider() => Divider(
        color: Colors.white.withOpacity(0.08),
        height: 1,
      );

  Widget _buildSitesCard() {
    return _glassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'فحص المواقع',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          ..._siteResults.entries.map((e) {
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
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      e.key,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                  Text(
                    ok == null ? '-' : ok ? 'يفتح' : 'محظور',
                    style: TextStyle(
                      color: ok == null
                          ? Colors.grey
                          : ok
                              ? Colors.greenAccent
                              : Colors.redAccent,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildStatsCard() {
    return _glassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'إحصائيات الجلسة',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _statColumn('أعلى تنزيل', '${_maxDownload.toStringAsFixed(1)}'),
              _statColumn('أعلى رفع', '${_maxUpload.toStringAsFixed(1)}'),
              _statColumn(
                'متوسط تنزيل',
                _samples > 0
                    ? '${(_sumDownload / _samples).toStringAsFixed(1)}'
                    : '-',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statColumn(String label, String value) {
    return Column(
      children: [
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: Colors.cyanAccent,
            fontWeight: FontWeight.bold,
            fontSize: 18,
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryCard() {
    return _glassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.history, color: Colors.cyanAccent),
              const SizedBox(width: 8),
              const Text(
                'سجل الفحوصات',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              if (_history.isNotEmpty)
                TextButton(
                  onPressed: () async {
                    _history.clear();
                    await _saveHistory();
                    setState(() {});
                  },
                  child: const Text('مسح الكل'),
                ),
            ],
          ),
          if (_history.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'لا يوجد سجل بعد — قم بفحص وأوقف الفحص ليحفظ النتيجة',
                style: TextStyle(color: Colors.white54, fontSize: 13),
              ),
            )
          else
            ..._history.take(10).map((h) {
              final sc = h['score'] ?? 0;
              final color = sc >= 80
                  ? Colors.greenAccent
                  : sc >= 50
                      ? Colors.amberAccent
                      : Colors.redAccent;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: color.withOpacity(0.5)),
                      ),
                      child: Text(
                        '$sc',
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${h['download']} ↓  ${h['upload']} ↑ Mbps',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            h['date'] ?? '',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}
