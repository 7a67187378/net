import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:network_info_plus/network_info_plus.dart';

void main() => runApp(const NetCheckerApp());

class NetCheckerApp extends StatelessWidget {
  const NetCheckerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'فحص الإنترنت',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primarySwatch: Colors.teal,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF121212),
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
  String _ping = '-';
  String _downloadSpeed = '-';
  String _uploadSpeed = '-';
  final Map<String, bool?> _siteResults = {
    'Google': null,
    'YouTube': null,
    'Facebook': null,
    'Wikipedia': null,
  };

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _startLiveCheck() async {
    if (_isChecking) {
      // إيقاف
      _timer?.cancel();
      setState(() => _isChecking = false);
      return;
    }

    setState(() {
      _isChecking = true;
      _connectionStatus = 'جاري الفحص...';
      for (var k in _siteResults.keys) {
        _siteResults[k] = null;
      }
    });

    // فحص أولي: نوع الاتصال + اسم الشبكة + المواقع
    await _checkInitial();

    // تحديث السرعة والـ ping كل ثانية
    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      await _updateSpeedAndPing();
    });
  }

  Future<void> _checkInitial() async {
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

    // 2. اسم شبكة WiFi
    try {
      final info = NetworkInfo();
      final wifiName = await info.getWifiName();
      _wifiName = (wifiName != null && wifiName.isNotEmpty && wifiName != 'null')
          ? wifiName.replaceAll('"', '')
          : 'غير متاح';
    } catch (_) {
      _wifiName = 'غير متاح';
    }

    if (mounted) setState(() {});

    // 3. فحص المواقع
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
        _ping = '${sw.elapsedMilliseconds} ms';
      } else {
        _connectionStatus = 'غير متصل';
        _ping = '-';
      }
    } catch (_) {
      _connectionStatus = 'غير متصل';
      _ping = '-';
    }

    // سرعة التنزيل (تنزيل 500KB كل ثانية)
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
        _downloadSpeed = '${mbps.toStringAsFixed(2)} Mbps';
      }
    } catch (_) {
      _downloadSpeed = 'فشل';
    }

    // سرعة الرفع (رفع 300KB كل ثانية)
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
        _uploadSpeed = '${mbps.toStringAsFixed(2)} Mbps';
      }
    } catch (_) {
      _uploadSpeed = 'فشل';
    }

    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('فحص الإنترنت الشامل'),
        centerTitle: true,
        backgroundColor: Colors.teal.shade800,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SizedBox(
            width: double.infinity,
            height: 56,
            child: ElevatedButton.icon(
              onPressed: _startLiveCheck,
              icon: Icon(_isChecking ? Icons.stop : Icons.speed),
              label: Text(
                _isChecking ? 'إيقاف الفحص' : 'ابدأ الفحص المستمر',
                style: const TextStyle(fontSize: 18),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: _isChecking ? Colors.red : Colors.teal,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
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
          _buildCard(
            icon: Icons.network_check,
            iconColor: Colors.blue,
            title: 'نوع الاتصال',
            value: _connectionType,
          ),
          _buildCard(
            icon: Icons.wifi_tethering,
            iconColor: Colors.lightGreen,
            title: 'اسم الشبكة (WiFi)',
            value: _wifiName,
          ),
          _buildCard(
            icon: Icons.timer,
            iconColor: Colors.cyan,
            title: 'زمن الاستجابة (Ping)',
            value: _ping,
          ),
          _buildCard(
            icon: Icons.download,
            iconColor: Colors.greenAccent,
            title: 'سرعة التنزيل (مباشر)',
            value: _downloadSpeed,
          ),
          _buildCard(
            icon: Icons.upload,
            iconColor: Colors.amberAccent,
            title: 'سرعة الرفع (مباشر)',
            value: _uploadSpeed,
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
              color: const Color(0xFF1E1E1E),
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
                  ok == null
                      ? '-'
                      : ok
                          ? 'يفتح'
                          : 'محظور/فشل',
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
    );
  }

  Widget _buildCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String value,
  }) {
    return Card(
      color: const Color(0xFF1E1E1E),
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
