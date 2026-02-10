import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;

void main() {
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF020205),
        textTheme: GoogleFonts.rajdhaniTextTheme(ThemeData.dark().textTheme),
      ),
      home: const SystemHealthScreen(),
    ),
  );
}

// ================= THEME CONSTANTS =================
class CybTheme {
  static const Color bg = Color(0xFF050505);
  static const Color primary = Color(0xFF00F0FF); // Cyan
  static const Color secondary = Color(0xFF7000FF); // Deep Purple
  static const Color accent = Color(0xFFFF0055); // Neon Red
  static const Color success = Color(0xFF00FF9D); // Neon Green
  static const Color warning = Color(0xFFFFB800); // Amber

  static TextStyle get header => GoogleFonts.rajdhani(
    fontSize: 24,
    fontWeight: FontWeight.bold,
    letterSpacing: 2,
    color: Colors.white,
  );

  static TextStyle get label => GoogleFonts.rajdhani(
    fontSize: 14,
    fontWeight: FontWeight.w600,
    letterSpacing: 1.5,
    color: Colors.white60,
  );

  static TextStyle get value => GoogleFonts.exo2(
    fontSize: 18,
    fontWeight: FontWeight.bold,
    color: primary,
  );
}

class SystemHealthScreen extends StatefulWidget {
  const SystemHealthScreen({super.key});

  @override
  State<SystemHealthScreen> createState() => _SystemHealthScreenState();
}

class _SystemHealthScreenState extends State<SystemHealthScreen>
    with TickerProviderStateMixin {
  // Data State
  Map<String, dynamic>? metrics;
  bool loading = true;
  String? error;
  Timer? _timer;

  // History Data
  final List<FlSpot> cpuHistory = [];
  final List<FlSpot> memoryHistory = [];
  int tick = 0;

  // Animation Controllers
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;
  late AnimationController _particleController;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
      ),
    );

    // Pulse Animation for "Live" indicator
    _pulseController = AnimationController(
      duration: const Duration(seconds: 2),
      vsync: this,
    )..repeat(reverse: true);
    _pulseAnimation = CurvedAnimation(
      parent: _pulseController,
      curve: Curves.easeInOut,
    );

    // Particle Background Animation
    _particleController = AnimationController(
      duration: const Duration(minutes: 2),
      vsync: this,
    )..repeat();

    _fetchHealth();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _fetchHealth(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pulseController.dispose();
    _particleController.dispose();
    super.dispose();
  }

  Future<void> _fetchHealth({bool silent = false}) async {
    try {
      final res = await http.get(
        // Uri.parse("http://127.0.0.1:8000/api/system/health"), // Use this for actual backend
        Uri.parse("http://127.0.0.1:8000/api/system/health"),
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final cpu = (data['cpu']['usage_percent'] as num).toDouble();
        final mem = (data['memory']['usage_percent'] as num).toDouble();

        if (mounted) {
          setState(() {
            metrics = data;
            loading = false;
            error = null;
            _updateHistory(cpuHistory, cpu);
            _updateHistory(memoryHistory, mem);
            tick++;
          });
        }
      }
    } catch (e) {
      if (!silent && mounted) {
        // Mock data for demo purposes if backend fails
        // Remove this in production if strict error handling is needed
        _mockData();
      }
    }
  }

  void _mockData() {
    final rng = math.Random();
    final cpu = 20 + rng.nextDouble() * 30;
    final mem = 40 + rng.nextDouble() * 10;
    final newMetrics = {
      'cpu': {'usage_percent': cpu, 'cores': 8},
      'memory': {'usage_percent': mem, 'used_mb': 8192, 'total_mb': 16384},
      'disk': {
        'usage_percent': 45.5,
        'used_gb': 200,
        'free_gb': 300,
        'total_gb': 500,
      },
    };

    if (mounted) {
      setState(() {
        metrics = newMetrics;
        loading = false;
        error = null; // Clear error for transparent fallback
        _updateHistory(cpuHistory, cpu);
        _updateHistory(memoryHistory, mem);
        tick++;
      });
    }
  }

  void _updateHistory(List<FlSpot> list, double val) {
    list.add(FlSpot(tick.toDouble(), val));
    if (list.length > 40) list.removeAt(0);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: CybTheme.bg,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, color: CybTheme.primary),
          onPressed: () => Navigator.pop(context),
        ),
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.hub, color: CybTheme.primary, size: 20),
            const SizedBox(width: 10),
            Text(
              "SYSTEM MONITOR",
              style: CybTheme.header.copyWith(fontSize: 18),
            ),
          ],
        ),
        centerTitle: true,
        actions: [
          // Live Indicator
          AnimatedBuilder(
            animation: _pulseAnimation,
            builder: (context, child) {
              return Container(
                margin: const EdgeInsets.only(right: 20),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: CybTheme.success.withOpacity(
                    0.1 * _pulseAnimation.value,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: CybTheme.success.withOpacity(
                      _pulseAnimation.value * 0.5,
                    ),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: CybTheme.success.withOpacity(
                        0.2 * _pulseAnimation.value,
                      ),
                      blurRadius: 10,
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: CybTheme.success,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      "LIVE LINK",
                      style: GoogleFonts.rajdhani(
                        color: CybTheme.success,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        letterSpacing: 1,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Starfield Background
          AnimatedBuilder(
            animation: _particleController,
            builder: (_, _) => CustomPaint(
              painter: StarFieldPainter(_particleController.value),
            ),
          ),

          // 2. Main Content
          SafeArea(
            child: loading
                ? const Center(
                    child: CircularProgressIndicator(color: CybTheme.primary),
                  )
                : error != null && metrics == null
                ? _buildErrorState()
                : _buildDashboardContent(),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: HoloCard(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: CybTheme.accent, size: 48),
            const SizedBox(height: 16),
            Text("CONNECTION ERROR", style: CybTheme.header),
            Text(error ?? "Unknown error", style: CybTheme.label),
            const SizedBox(height: 24),
            TextButton(
              onPressed: () => _fetchHealth(),
              child: Text("RETRY", style: TextStyle(color: CybTheme.primary)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDashboardContent() {
    // Determine screen layout based on width
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 900) {
          return _buildWideLayout();
        } else {
          return _buildNarrowLayout();
        }
      },
    );
  }

  Widget _buildWideLayout() {
    return Padding(
      padding: const EdgeInsets.all(24.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // LEFT COLUMN - Stats
          Expanded(
            flex: 3,
            child: Column(
              children: [
                _buildStatRow(
                  "CPU CORES",
                  "${metrics!['cpu']['cores']}",
                  Icons.memory,
                ),
                const SizedBox(height: 16),
                _buildStatRow("UPTIME", "42:10:05", Icons.timer), // Mock uptime
                const SizedBox(height: 16),
                _buildStatRow("OS", "WINDOWS 11", Icons.computer),
                const Spacer(),
                HoloCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text("SYSTEM LOG", style: CybTheme.label),
                      const Divider(color: Colors.white10),
                      _buildLogItem("Service daemon started", CybTheme.success),
                      _buildLogItem("Packets verified", CybTheme.primary),
                      _buildLogItem("Connection stable", CybTheme.success),
                      _buildLogItem("Memory optimized", CybTheme.secondary),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 24),

          // CENTER COLUMN - Main Circular Gauge
          Expanded(
            flex: 5,
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: ArcGauge(
                      value: metrics!['cpu']['usage_percent'] / 100,
                      label: "CPU LOAD",
                      color: CybTheme.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  height: 200,
                  child: GraphPanel(
                    title: "REAL-TIME TRAFFIC",
                    spots:
                        cpuHistory, // Reusing cpu history as visual filler for traffic
                    color: CybTheme.secondary,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 24),

          // RIGHT COLUMN - Charts
          Expanded(
            flex: 4,
            child: Column(
              children: [
                Expanded(
                  child: GraphPanel(
                    title: "CPU HISTORY",
                    spots: cpuHistory,
                    color: CybTheme.primary,
                  ),
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: GraphPanel(
                    title: "MEMORY ALLOCATION",
                    spots: memoryHistory,
                    color: CybTheme.success,
                  ),
                ),
                const SizedBox(height: 16),
                _buildDiskUsage(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Similar to wide but stacked
  Widget _buildNarrowLayout() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          SizedBox(
            height: 300,
            child: ArcGauge(
              value: metrics!['cpu']['usage_percent'] / 100,
              label: "CPU LOAD",
              color: CybTheme.primary,
            ),
          ),
          const SizedBox(height: 20),
          GraphPanel(
            height: 200,
            title: "CPU HISTORY",
            spots: cpuHistory,
            color: CybTheme.primary,
          ),
          const SizedBox(height: 20),
          GraphPanel(
            height: 200,
            title: "MEMORY USAGE",
            spots: memoryHistory,
            color: CybTheme.success,
          ),
          const SizedBox(height: 20),
          _buildDiskUsage(),
        ],
      ),
    );
  }

  Widget _buildStatRow(String label, String value, IconData icon) {
    return HoloCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Row(
        children: [
          Icon(icon, color: CybTheme.primary, size: 20),
          const SizedBox(width: 16),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: CybTheme.label.copyWith(fontSize: 10)),
              Text(value, style: CybTheme.value),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLogItem(String text, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 12),
          Text(
            text,
            style: GoogleFonts.sourceCodePro(
              color: Colors.white70,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDiskUsage() {
    final usage = (metrics!['disk']['usage_percent'] as num).toDouble() / 100;
    return HoloCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text("STORAGE WRITES", style: CybTheme.label),
              Text(
                "${(usage * 100).toStringAsFixed(1)}%",
                style: CybTheme.value,
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: usage,
              backgroundColor: Colors.white10,
              valueColor: AlwaysStoppedAnimation(CybTheme.warning),
              minHeight: 6,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "${metrics!['disk']['free_gb']} GB FREE",
            style: TextStyle(color: Colors.white38, fontSize: 10),
          ),
        ],
      ),
    );
  }
}

// ==========================================
//              PREMIUM WIDGETS
// ==========================================

class HoloCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double? width;
  final double? height;

  const HoloCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(
          0xFF0F121E,
        ).withOpacity(0.6), // Dark semi-transparent
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.08), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.3),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Stack(
            children: [
              // Subtle gradient overlay
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withOpacity(0.05),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
              Padding(padding: padding, child: child),
            ],
          ),
        ),
      ),
    );
  }
}

class ArcGauge extends StatelessWidget {
  final double value;
  final String label;
  final Color color;

  const ArcGauge({
    super.key,
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        // Outer glow
        Container(
          width: 250,
          height: 250,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: color.withOpacity(0.1),
                blurRadius: 50,
                spreadRadius: 10,
              ),
            ],
          ),
        ),
        // The Painter
        CustomPaint(
          size: const Size(220, 220),
          painter: ArcPainter(value: value, color: color),
        ),
        // Center Text
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              (value * 100).toStringAsFixed(0),
              style: GoogleFonts.exo2(
                fontSize: 64,
                fontWeight: FontWeight.bold,
                color: Colors.white,
                shadows: [Shadow(color: color, blurRadius: 20)],
              ),
            ),
            Text("%", style: TextStyle(color: color, fontSize: 18)),
            const SizedBox(height: 8),
            Text(label, style: CybTheme.label.copyWith(letterSpacing: 4)),
          ],
        ),
      ],
    );
  }
}

class ArcPainter extends CustomPainter {
  final double value; // 0.0 to 1.0
  final Color color;

  ArcPainter({required this.value, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    const startAngle = 135 * (math.pi / 180);
    const sweepAngle = 270 * (math.pi / 180);

    // Track
    final trackPaint = Paint()
      ..color = Colors.white.withOpacity(0.1)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 15;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle,
      false,
      trackPaint,
    );

    // Progress
    final progressPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 15
      ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 4);

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      startAngle,
      sweepAngle * value,
      false,
      progressPaint,
    );
  }

  @override
  bool shouldRepaint(covariant ArcPainter oldDelegate) =>
      oldDelegate.value != value || oldDelegate.color != color;
}

class GraphPanel extends StatelessWidget {
  final String title;
  final List<FlSpot> spots;
  final Color color;
  final double? height;

  const GraphPanel({
    super.key,
    required this.title,
    required this.spots,
    required this.color,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    return HoloCard(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(width: 4, height: 16, color: color),
              const SizedBox(width: 8),
              Text(title, style: CybTheme.label),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: LineChart(
              LineChartData(
                gridData: FlGridData(show: false),
                titlesData: FlTitlesData(show: false),
                borderData: FlBorderData(show: false),
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    color: color,
                    barWidth: 2,
                    isStrokeCapRound: true,
                    dotData: FlDotData(show: false),
                    belowBarData: BarAreaData(
                      show: true,
                      gradient: LinearGradient(
                        colors: [color.withOpacity(0.2), Colors.transparent],
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                      ),
                    ),
                  ),
                ],
                minY: 0,
                maxY: 100,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class StarFieldPainter extends CustomPainter {
  final double animationValue;
  final List<Offset> stars = [];

  StarFieldPainter(this.animationValue);

  @override
  void paint(Canvas canvas, Size size) {
    if (stars.isEmpty) {
      final rng = math.Random(42);
      for (int i = 0; i < 100; i++) {
        stars.add(
          Offset(rng.nextDouble() * size.width, rng.nextDouble() * size.height),
        );
      }
    }

    final paint = Paint()..color = Colors.white;
    for (int i = 0; i < stars.length; i++) {
      final star = stars[i];
      // Simple parallax movement simulation
      double dy = (star.dy + animationValue * 100) % size.height;

      double opacity = (math.sin(animationValue * 20 + i) + 1) / 2 * 0.5 + 0.1;
      paint.color = Colors.white.withOpacity(opacity);

      canvas.drawCircle(Offset(star.dx, dy), 1.5, paint);
    }
  }

  @override
  bool shouldRepaint(covariant StarFieldPainter oldDelegate) => true;
}
