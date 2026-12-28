import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:battery_plus/battery_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';

void main() => runApp(const NetCheckerApp());

class NetCheckerApp extends StatelessWidget {
  const NetCheckerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'محلل الإنترنت الاحترافي',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primarySwatch: Colors.teal,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0B0B0D),
        fontFamily: 'Cairo',
        cardTheme: CardTheme(
          color: const Color(0xFF1A1A1D),
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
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
  Timer? _timer;

  String _connectionStatus = 'لم يتم الفحص بعد';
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
  String _batteryState = '-';
  String _dnsStatus = '-';
  String _ramInfo = '-';

  double _downloadValue = 0;
  double _uploadValue = 0;
  double _maxDownload = 0;
  double _maxUpload = 0;
  double _sumDownload = 0;
  double _sumUpload = 0;
  int _samples = 0;

  // قياس Jitter (تذبذب الـ Ping)
  final List<int> _pingHistory = [];
  final List<double> _downloadHistory = [];
  final List<double> _uploadHistory = [];

  final Map<String, bool?> _siteResults = {
    'Google': null,
    'YouTube': null,
    'Facebook': null,
    'Wikipedia': null,
  };

  @override
  void initState() {
    super.initState();
    _requestPermissions();
    _loadDeviceInfo();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _requestPermissions() async {
    await [
      Permission.location,
      Permission.locationWhenInUse,
    ].request();
  }

  Future<void> _loadDeviceInfo() async {
    // بطارية
    try {
      final battery = Battery();
      final level = await battery.batteryLevel;
      final state = await battery.batteryState;
      _battery = '$level%';
      _batteryState = state == BatteryState.charging
          ? 'جاري الشحن ⚡'
          : state == BatteryState.full
              ? 'ممتلئة'
              : state == BatteryState.discharging
                  ? 'يتم التفريغ'
                  : 'غير معروف';
    } catch (_) {
      _battery = 'غير متاح';
      _batteryState = 'غير متاح';
    }

    // معلومات الجهاز
    try {
      final deviceInfo = DeviceInfoPlugin();
      final androidInfo = await deviceInfo.androidInfo;
      _deviceInfo = '${androidInfo.brand} ${androidInfo.model}\n'
          'Android ${androidInfo.version.release} (SDK ${androidInfo.version.sdkInt})';
      _ramInfo = '${androidInfo.isPhysicalDevice ? "حقيقي" : "محاكي"}';
    } catch (_) {
      _deviceInfo = '${Platform.operatingSystem}';
    }

    if (mounted) setState(() {});
  }

  Future<void> _startLiveCheck() async {
    if (_isChecking) {
      _timer?.cancel();
      setState(() => _isChecking = false);
      return;
    }

    await _requestPermissions();

    setState(() {
      _isChecking = true;
      _connectionStatus = 'جاري الفحص...';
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
    // 1. نوع الاتصال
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

    // 2. اسم الشبكة
    try {
      final info = NetworkInfo();
      final wifiName = await info.getWifiName();
      _wifiName = (wifiName != null && wifiName.isNotEmpty && wifiName != 'null')
          ? wifiName.replaceAll('"', '')
          : 'يتطلب صلاحية الموقع + GPS';
    } catch (_) {
      _wifiName = 'يتطلب صلاحية الموقع + GPS';
    }

    // 3. IP + ISP + الدولة (3 مصادر احتياطية)
    bool gotIp = false;
    final apis = [
      'https://ipapi.co/json/',
      'https://ipinfo.io/json',
      'https://ifconfig.me/all.json',
    ];

    for (final url in apis) {
      if (gotIp) break;
      try {
        final res = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          if (url.contains('ipapi.co')) {
            _ipAddress = data['ip']?.toString() ?? '-';
            _isp = data['org']?.toString() ?? '-';
            _country = data['country_name']?.toString() ?? '-';
            _city = data['city']?.toString() ?? '-';
          } else if (url.contains('ipinfo')) {
            _ipAddress = data['ip']?.toString() ?? '-';
            _isp = data['org']?.toString() ?? '-';
            _country = data['country']?.toString() ?? '-';
            _city = data['city']?.toString() ?? '-';
          } else {
            _ipAddress = data['ip_addr']?.toString() ?? '-';
            _isp = data['user_agent']?.toString() ?? '-';
          }
          gotIp = true;
        }
      } catch (_) {}
    }

    if (!gotIp) {
      _ipAddress = 'فشل الاتصال بمصادر IP';
    }

    // 4. فحص DNS
    try {
      final sw = Stopwatch()..start();
      final result = await InternetAddress.lookup('cloudflare.com')
          .timeout(const Duration(seconds: 4));
      sw.stop();
      if (result.isNotEmpty) {
        _dnsStatus = 'يعمل (${sw.elapsedMilliseconds} ms)';
      } else {
        _dnsStatus = 'فشل';
      }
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
    // Ping
    try {
      final sw = Stopwatch()..start();
      final result = await InternetAddress.lookup('google.com')
          .timeout(const Duration(seconds: 4));
      sw.stop();
      if (result.isNotEmpty) {
        _connectionStatus = 'متصل بالإنترنت';
        final ms = sw.elapsedMilliseconds;
        _ping = '$ms ms';
        _pingHistory.add(ms);
        if (_pingHistory.length > 10) _pingHistory.removeAt(0);

        // Jitter = متوسط الفروقات بين قياسات البينغ
        if (_pingHistory.length > 1) {
          double sumDiff = 0;
          for (int i = 1; i < _pingHistory.length; i++) {
            sumDiff += (_pingHistory[i] - _pingHistory[i - 1]).abs();
          }
          _jitter = '${(sumDiff / (_pingHistory.length - 1)).toStringAsFixed(1)} ms';
        }
      } else {
        _connectionStatus = 'غير متصل';
        _ping = '-';
      }
    } catch (_) {
      _connectionStatus = 'غير متصل';
      _ping = '-';
    }

    // سرعة تنزيل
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

    // سرعة رفع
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
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('محلل الإنترنت الاحترافي', style: TextStyle(fontWeight: FontWeight.bold)),
        centerTitle: true,
        backgroundColor: Colors.teal.shade900,
        elevation: 0,
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await _loadDeviceInfo();
          await _loadBasicInfo();
          if (mounted) setState(() {});
        },
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SizedBox(
              width: double.infinity,
              height: 60,
              child: ElevatedButton.icon(
                onPressed: _startLiveCheck,
                icon: Icon(_isChecking ? Icons.stop : Icons.speed, size: 28),
                label: Text(
                  _isChecking ? 'إيقاف الفحص' : 'ابدأ الفحص المباشر',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _isChecking ? Colors.red : Colors.teal,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // حالة الاتصال
            _buildCard(
              icon: _connectionStatus == 'متصل بالإنترنت'
                  ? Icons.wifi
                  : Icons.wifi_off,
              iconColor: _connectionStatus == 'متصل بالإنترنت'
                  ? Colors.green
                  : Colors.red,
              title: 'حالة الاتصال',
              value: _connectionStatus,
            ),

            // نوع الاتصال
            _buildCard(
              icon: Icons.network_check,
              iconColor: Colors.blue,
              title: 'نوع الاتصال',
              value: _connectionType,
            ),

            // اسم الشبكة
            _buildCard(
              icon: Icons.wifi_tethering,
              iconColor: Colors.lightGreen,
              title: 'اسم الشبكة (WiFi)',
              value: _wifiName,
            ),

            // IP
            _buildCard(
              icon: Icons.language,
              iconColor: Colors.purple,
              title: 'عنوان IP العام',
              value: _ipAddress,
            ),

            // ISP
            _buildCard(
              icon: Icons.business,
              iconColor: Colors.orange,
              title: 'مزود الخدمة (ISP)',
              value: _isp,
            ),

            // الدولة + المدينة
            _buildCard(
              icon: Icons.location_on,
              iconColor: Colors.redAccent,
              title: 'الدولة / المدينة',
              value: '$_country / $_city',
            ),

            // ping
            _buildCard(
              icon: Icons.timer,
              iconColor: Colors.cyan,
              title: 'زمن الاستجابة (Ping)',
              value: _ping,
            ),

            // Jitter
            _buildCard(
              icon: Icons.timeline,
              iconColor: Colors.tealAccent,
              title: 'تذبذب الاتصال (Jitter)',
              value: _jitter,
            ),

            // DNS
            _buildCard(
              icon: Icons.dns,
              iconColor: Colors.blueAccent,
              title: 'فحص DNS',
              value: _dnsStatus,
            ),

            // سرعة التنزيل
            _buildCard(
              icon: Icons.download,
              iconColor: Colors.greenAccent,
              title: 'سرعة التنزيل (مباشر)',
              value: _downloadSpeed,
            ),

            // سرعة الرفع
            _buildCard(
              icon: Icons.upload,
              iconColor: Colors.amberAccent,
              title: 'سرعة الرفع (مباشر)',
              value: _uploadSpeed,
            ),

            // رسم بياني
            _buildLiveGraph(),

            // إحصائيات
            _buildStatsCard(),

            // معلومات الجهاز
            _buildCard(
              icon: Icons.smartphone,
              iconColor: Colors.indigoAccent,
              title: 'معلومات الجهاز',
              value: _deviceInfo,
            ),

            // البطارية
            _buildCard(
              icon: Icons.battery_full,
              iconColor: Colors.green,
              title: 'البطارية',
              value: '$_battery ($_batteryState)',
            ),

            const SizedBox(height: 12),
            const Text(
              'فحص المواقع:',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            ..._siteResults.entries.map((e) {
              final ok = e.value;
              return Card(
                margin: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: Icon(
                    ok == null
                        ? Icons.hourglass_empty
                        : ok
                            ? Icons.check_circle
                            : Icons.cancel,
                    color: ok == null
                        ? Colors.grey
                        : ok
                            ? Colors.green
                            : Colors.red,
                  ),
                  title: Text(e.key, style: const TextStyle(color: Colors.white)),
                  trailing: Text(
                    ok == null ? '-' : ok ? 'يفتح' : 'محظور/فشل',
                    style: TextStyle(
                      color: ok == null
                          ? Colors.grey
                          : ok
                              ? Colors.green
                              : Colors.red,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveGraph() {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '📈 الرسم البياني الحي للسرعة',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 120,
              child: CustomPaint(
                size: const Size(double.infinity, 120),
                painter: _SpeedGraphPainter(
                  downloadData: _downloadHistory,
                  uploadData: _uploadHistory,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _legend('تنزيل', Colors.greenAccent),
                _legend('رفع', Colors.amberAccent),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _legend(String label, Color color) {
    return Row(
      children: [
        Container(width: 12, height: 12, color: color),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
      ],
    );
  }

  Widget _buildStatsCard() {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '📊 إحصائيات الجلسة',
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
                _statColumn('أعلى تنزيل', '${_maxDownload.toStringAsFixed(1)} Mbps'),
                _statColumn('أعلى رفع', '${_maxUpload.toStringAsFixed(1)} Mbps'),
                _statColumn(
                  'متوسط تنزيل',
                  _samples > 0
                      ? '${(_sumDownload / _samples).toStringAsFixed(1)} Mbps'
                      : '-',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _statColumn(String label, String value) {
    return Column(
      children: [
        Text(label, style: const TextStyle(color: Colors.grey, fontSize: 12)),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
      ],
    );
  }

  Widget _buildCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String value,
  }) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: ListTile(
        leading: Icon(icon, color: iconColor, size: 30),
        title: Text(
          title,
          style: const TextStyle(color: Colors.grey, fontSize: 14),
        ),
        subtitle: Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class _SpeedGraphPainter extends CustomPainter {
  final List<double> downloadData;
  final List<double> uploadData;

  _SpeedGraphPainter({required this.downloadData, required this.uploadData});

  @override
  void paint(Canvas canvas, Size size) {
    final maxVal = [
      ...downloadData,
      ...uploadData,
    ].fold<double>(1.0, (a, b) => a > b ? a : b);

    final downloadPaint = Paint()
      ..color = Colors.greenAccent
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;

    final uploadPaint = Paint()
      ..color = Colors.amberAccent
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;

    _drawLine(canvas, size, downloadData, maxVal, downloadPaint);
    _drawLine(canvas, size, uploadData, maxVal, uploadPaint);
  }

  void _drawLine(Canvas canvas, Size size, List<double> data, double maxVal,
      Paint paint) {
    if (data.isEmpty) return;
    final path = Path();
    final stepX = size.width / (data.length - 1 == 0 ? 1 : data.length - 1);
    for (int i = 0; i < data.length; i++) {
      final x = i * stepX;
      final y = size.height - (data[i] / maxVal) * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
