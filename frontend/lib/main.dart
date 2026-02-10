import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:frontend/system_health_screen.dart';
import 'package:http/http.dart' as http;
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';
import 'package:path_provider/path_provider.dart';

// --- ADD THIS IMPORT ---
import 'proposal_builder_screen.dart';

void main() {
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      title: "RFP Editor Workbench",
      themeMode: ThemeMode.dark,
      theme: ThemeData(
        brightness: Brightness.dark,
        primaryColor: Colors.cyanAccent,
        scaffoldBackgroundColor: Colors.transparent,
        fontFamily: 'Roboto',
        colorScheme: const ColorScheme.dark(
          primary: Colors.cyanAccent,
          secondary: Colors.blueAccent,
          surface: Color(0xFF1E293B),
        ),
        useMaterial3: true,
      ),
      home: const RfpEditorScreen(),
    ),
  );
}

// --- DATA MODEL ---
class InsightItem {
  int id;
  String section;
  String details;
  String quote;
  List<int> pageNumbers;

  InsightItem({
    required this.id,
    required this.section,
    required this.details,
    required this.quote,
    required this.pageNumbers,
  });

  factory InsightItem.fromJson(Map<String, dynamic> json) {
    return InsightItem(
      id: json['id'] ?? 0,
      section: json['section'] ?? "Unknown",
      details: json['details'] ?? "",
      quote: json['verbatim_quote'] ?? "",
      pageNumbers: List<int>.from(json['page_numbers'] ?? []),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'section': section,
    'details': details,
    'verbatim_quote': quote,
    'page_numbers': pageNumbers,
  };
}

// --- GLASS CONTAINER WIDGET ---
class GlassContainer extends StatelessWidget {
  final Widget child;
  final double blur;
  final double opacity;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final BorderRadius? borderRadius;
  final bool withBorder;
  final double? width;
  final double? height;

  const GlassContainer({
    super.key,
    required this.child,
    this.blur = 10,
    this.opacity = 0.15,
    this.padding = const EdgeInsets.all(16),
    this.margin,
    this.borderRadius,
    this.withBorder = true,
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      margin: margin,
      child: ClipRRect(
        borderRadius: borderRadius ?? BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: opacity),
              borderRadius: borderRadius ?? BorderRadius.circular(16),
              border: withBorder
                  ? Border.all(
                      color: Colors.white.withValues(alpha: 0.2),
                      width: 1.0,
                    )
                  : null,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.2),
                  blurRadius: 10,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class RfpEditorScreen extends StatefulWidget {
  const RfpEditorScreen({super.key});

  @override
  State<RfpEditorScreen> createState() => _RfpEditorScreenState();
}

class _RfpEditorScreenState extends State<RfpEditorScreen> {
  final PdfViewerController _pdfController = PdfViewerController();
  final GlobalKey<SfPdfViewerState> _pdfViewerKey = GlobalKey();
  PdfTextSearchResult _searchResult = PdfTextSearchResult();

  Uint8List? _pdfBytes;
  String _currentFilename = "document.pdf";
  bool _isLoading = false;
  String? _errorMessage;

  List<InsightItem> _insights = [];
  List<InsightItem> _filteredInsights = [];

  double _leftPanelWidthRatio = 0.50;
  bool _showRawTextOnLeft = false;

  final TextEditingController _leftSearchController = TextEditingController();
  final TextEditingController _rightSearchController = TextEditingController();

  // --- ADD THIS FUNCTION INSIDE _RfpEditorScreenState ---
  void _copyRawAnalysisToClipboard() {
    if (_insights.isEmpty) {
      _showSnack("No content to copy.");
      return;
    }

    StringBuffer buffer = StringBuffer();
    buffer.writeln("EXECUTIVE SUMMARY");
    buffer.writeln("=================\n");

    for (var item in _insights) {
      String content = item.details.isNotEmpty ? item.details : item.quote;
      buffer.writeln(item.section.toUpperCase());
      buffer.writeln("-" * item.section.length);
      buffer.writeln(content);
      if (item.pageNumbers.isNotEmpty) {
        buffer.writeln("(Ref: Pg ${item.pageNumbers.join(', ')})");
      }
      buffer.writeln("\n");
    }

    Clipboard.setData(ClipboardData(text: buffer.toString()));
    _showSnack("Raw analysis copied to clipboard!");
  }

  // --- API LOGIC ---
  Future<void> _pickAndAnalyzePdf() async {
    FilePickerResult? result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      withData: true,
    );

    if (result != null) {
      setState(() {
        _pdfBytes = result.files.first.bytes;
        _currentFilename = result.files.first.name;
        _isLoading = true;
        _insights = [];
        _filteredInsights = [];
        _errorMessage = null;
      });

      await _uploadToFastAPI(result.files.first);
    }
  }

  Future<void> _uploadToFastAPI(PlatformFile file) async {
    // USE 127.0.0.1 for Windows/Web, 10.0.2.2 for Android Emulator
    var uri = Uri.parse("http://127.0.0.1:8000/analyze-pdf");

    var request = http.MultipartRequest('POST', uri);
    request.files.add(
      http.MultipartFile.fromBytes('file', file.bytes!, filename: file.name),
    );

    try {
      var streamedResponse = await request.send();
      var response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final List<dynamic> rawList = data['analysis'];

        setState(() {
          _insights = rawList.map((e) => InsightItem.fromJson(e)).toList();
          _filteredInsights = _insights;
          _isLoading = false;
        });
      } else {
        setState(() {
          _errorMessage = "Server Error: ${response.statusCode}";
          _isLoading = false;
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = "Connection Failed: $e";
        _isLoading = false;
      });
    }
  }

  // --- DOWNLOAD LOGIC ---
  Future<void> _downloadPdfReport() async {
    await _downloadFromBackend("download-pdf");
  }

  Future<void> _downloadWordReport() async {
    await _downloadFromBackend("download-word");
  }

  Future<void> _downloadPptReport() async {
    await _downloadFromBackend("download-ppt");
  }

  Future<void> _downloadFromBackend(String endpoint) async {
    if (_insights.isEmpty) {
      _showSnack("No data to export!");
      return;
    }
    _showSnack("Generating file on server...");

    try {
      final url = Uri.parse("http://127.0.0.1:8000/$endpoint");

      final body = jsonEncode({
        "filename": _currentFilename,
        "analysis": _insights.map((e) => e.toJson()).toList(),
      });

      final response = await http.post(
        url,
        headers: {"Content-Type": "application/json"},
        body: body,
      );

      if (response.statusCode == 200) {
        String extension = "pdf";
        if (endpoint.contains("word")) {
          extension = "docx";
        } else if (endpoint.contains("ppt")) {
          extension = "pptx";
        }

        final directory = await getApplicationDocumentsDirectory();
        final path =
            '${directory.path}/RFP_Export_${DateTime.now().millisecondsSinceEpoch}.$extension';

        final file = File(path);
        await file.writeAsBytes(response.bodyBytes);

        _showSnack("File Saved: $path");
      } else {
        _showSnack("Server Error: ${response.statusCode}");
      }
    } catch (e) {
      _showSnack("Download Failed: $e");
    }
  }

  void _downloadTextReport() async {
    StringBuffer report = StringBuffer();
    report.writeln("EXECUTIVE SUMMARY REPORT");
    report.writeln("========================\n");

    for (var item in _insights) {
      String content = item.details.isNotEmpty ? item.details : item.quote;
      report.writeln(item.section.toUpperCase());
      report.writeln("-" * item.section.length);
      report.writeln(content);
      if (item.pageNumbers.isNotEmpty) {
        report.writeln("(Ref: Page ${item.pageNumbers.join(', ')})");
      }
      report.writeln("\n");
    }

    try {
      final directory = await getApplicationDocumentsDirectory();
      final file = File('${directory.path}/rfp_executive_summary.txt');
      await file.writeAsString(report.toString());
      _showSnack("Text Report Saved");
    } catch (e) {
      debugPrint("Download Error: $e");
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;

    // Clear existing snacks so they don't stack up
    ScaffoldMessenger.of(context).clearSnackBars();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.bold,
          ),
        ),
        backgroundColor: Colors.cyanAccent,
        behavior: SnackBarBehavior.floating,
        width: 350,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(50)),
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
        showCloseIcon: false,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // --- SEARCH & NAV ---
  void _filterLeftPanel(String query) {
    setState(() {
      if (query.isEmpty) {
        _filteredInsights = _insights;
      } else {
        _filteredInsights = _insights
            .where(
              (item) =>
                  item.section.toLowerCase().contains(query.toLowerCase()) ||
                  item.details.toLowerCase().contains(query.toLowerCase()),
            )
            .toList();
      }
    });
  }

  void _searchInPdf(String query) {
    if (query.isEmpty) return;
    _searchResult = _pdfController.searchText(query);
    setState(() {});
  }

  void _jumpToHighlight(InsightItem item) {
    if (item.pageNumbers.isNotEmpty) {
      _pdfController.jumpToPage(item.pageNumbers.first);
    }
    Future.delayed(const Duration(milliseconds: 500), () {
      if (item.quote.isNotEmpty) {
        _pdfController.searchText(item.quote);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment.topLeft,
          radius: 1.5,
          colors: [
            Color(0xFF0F2027),
            Color(0xFF203A43),
            Color(0xFF2C5364),
            Colors.black,
          ],
        ),
      ),
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: const Text(
            "RFP Editor Workbench",
            style: TextStyle(fontWeight: FontWeight.w300, letterSpacing: 1.2),
          ),
          centerTitle: true,
          backgroundColor: Colors.transparent,
          flexibleSpace: ClipRRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: Container(color: Colors.black.withValues(alpha: 0.2)),
            ),
          ),
          elevation: 0,
          actions: [
            _buildGlassIconButton(
              icon: Icons.monitor_heart_outlined,
              tooltip: "System Health",
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SystemHealthScreen()),
                );
              },
            ),
            const SizedBox(width: 8),

            _buildGlassIconButton(
              icon: Icons.upload_file,
              onTap: _pickAndAnalyzePdf,
              tooltip: "Upload PDF",
            ),
            const SizedBox(width: 8),

            // --- NEW GENERATE BUTTON ---
            _buildGlassIconButton(
              icon: Icons.auto_awesome, // Magic sparkle icon
              onTap: () {
                if (_insights.isEmpty) {
                  _showSnack("Please analyze a document first!");
                  return;
                }
                // Navigate to the Proposal Builder Screen
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => ProposalBuilderScreen(
                      filename: _currentFilename,
                      originalAnalysis: _insights,
                    ),
                  ),
                );
              },
              tooltip: "Generate Proposal",
            ),
            const SizedBox(width: 8),

            // --- DROPDOWN MENU ---
            Theme(
              data: Theme.of(context).copyWith(
                popupMenuTheme: PopupMenuThemeData(
                  color: const Color(0xFF1E293B),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.1),
                    ),
                  ),
                  textStyle: const TextStyle(color: Colors.white),
                ),
              ),
              child: PopupMenuButton<String>(
                tooltip: "Download Options",
                offset: const Offset(0, 50),
                icon: GlassContainer(
                  padding: const EdgeInsets.all(8),
                  borderRadius: BorderRadius.circular(8),
                  opacity: 0.1,
                  blur: 5,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.save_alt, color: Colors.cyanAccent, size: 20),
                      SizedBox(width: 4),
                      Icon(
                        Icons.arrow_drop_down,
                        color: Colors.cyanAccent,
                        size: 16,
                      ),
                    ],
                  ),
                ),
                onSelected: (String choice) {
                  switch (choice) {
                    case 'Text':
                      _downloadTextReport();
                      break;
                    case 'PDF':
                      _downloadPdfReport();
                      break;
                    case 'Word':
                      _downloadWordReport();
                      break;
                    case 'PPT':
                      _downloadPptReport();
                      break;
                  }
                },
                itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                  _buildPopupMenuItem(
                    'Text Report',
                    Icons.text_snippet,
                    'Text',
                  ),
                  const PopupMenuDivider(height: 1),
                  _buildPopupMenuItem(
                    'PDF Document',
                    Icons.picture_as_pdf,
                    'PDF',
                  ),
                  const PopupMenuDivider(height: 1),
                  _buildPopupMenuItem(
                    'Word Document',
                    Icons.description,
                    'Word',
                  ),
                  const PopupMenuDivider(height: 1),
                  _buildPopupMenuItem('PowerPoint', Icons.slideshow, 'PPT'),
                ],
              ),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: _pdfBytes == null
            ? _buildEmptyState()
            : Padding(
                padding: const EdgeInsets.all(12.0),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    double totalWidth = constraints.maxWidth;
                    double leftWidth = totalWidth * _leftPanelWidthRatio;
                    double rightWidth = totalWidth - leftWidth;

                    return Row(
                      children: [
                        // LEFT PANEL
                        SizedBox(
                          width: leftWidth,
                          child: Column(
                            children: [
                              _buildLeftHeader(),
                              const SizedBox(height: 12),
                              Expanded(
                                child: _showRawTextOnLeft
                                    ? _buildDocumentView()
                                    : _buildEditableAnalysisList(),
                              ),
                            ],
                          ),
                        ),
                        // DRAG HANDLE
                        GestureDetector(
                          onHorizontalDragUpdate: (details) {
                            setState(() {
                              double newRatio =
                                  (leftWidth + details.delta.dx) / totalWidth;
                              if (newRatio > 0.2 && newRatio < 0.8) {
                                _leftPanelWidthRatio = newRatio;
                              }
                            });
                          },
                          child: Container(
                            width: 12,
                            color: Colors.transparent,
                            child: Center(
                              child: Container(
                                height: 40,
                                width: 4,
                                decoration: BoxDecoration(
                                  color: Colors.cyanAccent.withValues(
                                    alpha: 0.5,
                                  ),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                          ),
                        ),
                        // RIGHT PANEL
                        SizedBox(
                          width: rightWidth - 12,
                          child: Column(
                            children: [
                              _buildRightHeader(),
                              const SizedBox(height: 12),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: const BorderRadius.only(
                                    bottomLeft: Radius.circular(16),
                                    bottomRight: Radius.circular(16),
                                  ),
                                  child: SfPdfViewer.memory(
                                    _pdfBytes!,
                                    controller: _pdfController,
                                    key: _pdfViewerKey,
                                    scrollDirection:
                                        PdfScrollDirection.vertical,
                                    enableDoubleTapZooming: true,
                                    pageLayoutMode:
                                        PdfPageLayoutMode.continuous,
                                    interactionMode: PdfInteractionMode.pan,
                                    currentSearchTextHighlightColor: Colors
                                        .cyanAccent
                                        .withValues(alpha: 0.4),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
      ),
    );
  }

  // --- HELPER FOR POPUP ITEMS ---
  PopupMenuItem<String> _buildPopupMenuItem(
    String text,
    IconData icon,
    String value,
  ) {
    return PopupMenuItem<String>(
      value: value,
      height: 40,
      child: Row(
        children: [
          Icon(icon, color: Colors.cyanAccent, size: 18),
          const SizedBox(width: 12),
          Text(
            text,
            style: const TextStyle(
              fontSize: 14,
              color: Colors.white,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGlassIconButton({
    required IconData icon,
    required VoidCallback onTap,
    required String tooltip,
  }) {
    return IconButton(
      icon: GlassContainer(
        padding: const EdgeInsets.all(8),
        borderRadius: BorderRadius.circular(8),
        opacity: 0.1,
        blur: 5,
        child: Icon(icon, color: Colors.cyanAccent, size: 20),
      ),
      onPressed: onTap,
      tooltip: tooltip,
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: GlassContainer(
        opacity: 0.1,
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.analytics_outlined,
              size: 80,
              color: Colors.cyanAccent.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 20),
            const Text(
              "Upload an RFP to Start Analysis",
              style: TextStyle(
                fontSize: 20,
                color: Colors.white70,
                fontWeight: FontWeight.w300,
              ),
            ),
            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  _errorMessage!,
                  style: const TextStyle(color: Colors.redAccent),
                  textAlign: TextAlign.center,
                ),
              ),
            const SizedBox(height: 30),
            ElevatedButton.icon(
              onPressed: _pickAndAnalyzePdf,
              icon: const Icon(Icons.upload, color: Colors.black),
              label: const Text(
                "Load PDF Document",
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.cyanAccent,
                padding: const EdgeInsets.symmetric(
                  horizontal: 30,
                  vertical: 20,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 10,
                shadowColor: Colors.cyanAccent.withValues(alpha: 0.4),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLeftHeader() {
    return GlassContainer(
      child: Column(
        children: [
          Row(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: Colors.black26,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white10),
                ),
                child: ToggleButtons(
                  isSelected: [!_showRawTextOnLeft, _showRawTextOnLeft],
                  onPressed: (index) =>
                      setState(() => _showRawTextOnLeft = index == 1),
                  constraints: const BoxConstraints(
                    minHeight: 36,
                    minWidth: 80,
                  ),
                  borderRadius: BorderRadius.circular(8),
                  selectedColor: Colors.black,
                  fillColor: Colors.cyanAccent,
                  color: Colors.white70,
                  renderBorder: false,
                  children: const [
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text("Workbench"),
                    ),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Text("Raw Doc"),
                    ),
                  ],
                ),
              ),
              const Spacer(),

              // --- UPDATED LOGIC HERE ---
              if (_showRawTextOnLeft)
                _buildGlassIconButton(
                  icon: Icons.copy,
                  onTap: _copyRawAnalysisToClipboard,
                  tooltip: "Copy Full Analysis",
                )
              else
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.cyanAccent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: Colors.cyanAccent.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    "${_filteredInsights.length} Sections",
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.cyanAccent,
                    ),
                  ),
                ),
            ],
          ),
          if (!_showRawTextOnLeft) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _leftSearchController,
              onChanged: _filterLeftPanel,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: "Search Analysis Cards...",
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.4),
                ),
                prefixIcon: const Icon(
                  Icons.search,
                  size: 16,
                  color: Colors.white70,
                ),
                isDense: true,
                filled: true,
                fillColor: Colors.black.withValues(alpha: 0.2),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                    color: Colors.cyanAccent,
                    width: 1,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRightHeader() {
    return GlassContainer(
      borderRadius: const BorderRadius.only(
        topLeft: Radius.circular(16),
        topRight: Radius.circular(16),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.description_outlined,
            color: Colors.cyanAccent,
            size: 18,
          ),
          const SizedBox(width: 8),
          const Text(
            "Document Preview",
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: Colors.white70,
            ),
          ),
          const Spacer(),
          SizedBox(
            width: 200,
            child: TextField(
              controller: _rightSearchController,
              onSubmitted: _searchInPdf,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: "Find in PDF...",
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.4),
                ),
                isDense: true,
                filled: true,
                fillColor: Colors.black.withValues(alpha: 0.2),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
                suffixIcon: const Icon(
                  Icons.search,
                  size: 16,
                  color: Colors.white70,
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.keyboard_arrow_up, color: Colors.cyanAccent),
            onPressed: () => _searchResult.previousInstance(),
          ),
          IconButton(
            icon: const Icon(
              Icons.keyboard_arrow_down,
              color: Colors.cyanAccent,
            ),
            onPressed: () => _searchResult.nextInstance(),
          ),
        ],
      ),
    );
  }

  Widget _buildEditableAnalysisList() {
    if (_isLoading) return const ShimmerLoading();
    return ListView.builder(
      padding: const EdgeInsets.only(top: 0, bottom: 20),
      itemCount: _filteredInsights.length,
      itemBuilder: (context, index) {
        final item = _filteredInsights[index];
        return EditableInsightCard(
          item: item,
          onJumpToPdf: () => _jumpToHighlight(item),
        );
      },
    );
  }

  Widget _buildDocumentView() {
    if (_isLoading) return const ShimmerLoading();
    if (_insights.isEmpty) {
      return const Center(
        child: Text(
          "No analysis generated yet.",
          style: TextStyle(color: Colors.white54),
        ),
      );
    }

    return GlassContainer(
      width: double.infinity,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Center(
              child: Text(
                "EXECUTIVE SUMMARY",
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  decoration: TextDecoration.underline,
                  decorationColor: Colors.cyanAccent,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 40),
            ..._insights.map((item) {
              String content = item.details.isNotEmpty
                  ? item.details
                  : item.quote;
              if (content.isEmpty) {
                content = "[No content extracted for this section]";
              }

              return Padding(
                padding: const EdgeInsets.only(bottom: 30),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.section.toUpperCase(),
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: Colors.cyanAccent,
                        letterSpacing: 1.1,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      content,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 1.6,
                        color: Colors.white70,
                      ),
                      textAlign: TextAlign.justify,
                    ),
                    if (item.pageNumbers.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(
                          "(Ref: Pg ${item.pageNumbers.join(', ')})",
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.3),
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}

class EditableInsightCard extends StatefulWidget {
  final InsightItem item;
  final VoidCallback onJumpToPdf;

  const EditableInsightCard({
    super.key,
    required this.item,
    required this.onJumpToPdf,
  });

  @override
  State<EditableInsightCard> createState() => _EditableInsightCardState();
}

class _EditableInsightCardState extends State<EditableInsightCard> {
  bool _isEditing = false;
  late TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    String initialText = widget.item.details;
    if (initialText.isEmpty && widget.item.quote.isNotEmpty) {
      initialText = widget.item.quote;
      widget.item.details = initialText;
    }
    _textController = TextEditingController(text: initialText);
  }

  void _toggleEdit() {
    setState(() {
      if (_isEditing) {
        widget.item.details = _textController.text;
      } else {
        _textController.text = widget.item.details;
      }
      _isEditing = !_isEditing;
    });
  }

  @override
  Widget build(BuildContext context) {
    String displayText = widget.item.details;
    if (displayText.isEmpty && widget.item.quote.isNotEmpty) {
      displayText = widget.item.quote;
    }

    return GlassContainer(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      opacity: 0.1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.item.section,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: Colors.cyanAccent,
                  ),
                ),
              ),
              if (widget.item.pageNumbers.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.blueAccent.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: Colors.blueAccent.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    "Pg ${widget.item.pageNumbers.join(',')}",
                    style: const TextStyle(
                      fontSize: 11,
                      color: Colors.blueAccent,
                    ),
                  ),
                ),
              InkWell(
                onTap: _toggleEdit,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: _isEditing
                        ? Colors.greenAccent.withValues(alpha: 0.2)
                        : Colors.white.withValues(alpha: 0.05),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    _isEditing ? Icons.check : Icons.edit,
                    size: 18,
                    color: _isEditing ? Colors.greenAccent : Colors.white70,
                  ),
                ),
              ),
            ],
          ),
          Divider(color: Colors.white.withValues(alpha: 0.1), height: 24),
          if (_isEditing)
            TextField(
              controller: _textController,
              maxLines: null,
              autofocus: true,
              style: const TextStyle(
                fontSize: 14,
                height: 1.4,
                color: Colors.white,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: Colors.black.withValues(alpha: 0.2),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.all(12),
                hintText: "Enter analysis details...",
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.3),
                ),
              ),
            )
          else
            InkWell(
              onTap: _toggleEdit,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  displayText.isEmpty
                      ? "Click pencil to add details."
                      : displayText,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: displayText.isEmpty
                        ? Colors.white30
                        : Colors.white.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),
          InkWell(
            onTap: widget.onJumpToPdf,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.format_quote,
                    size: 14,
                    color: Colors.white38,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.item.quote.isEmpty
                          ? "No quote available"
                          : widget.item.quote,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontStyle: FontStyle.italic,
                        fontSize: 12,
                        color: Colors.white54,
                      ),
                    ),
                  ),
                  const Icon(
                    Icons.arrow_forward,
                    size: 14,
                    color: Colors.cyanAccent,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class ShimmerLoading extends StatelessWidget {
  const ShimmerLoading({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: 5,
      padding: const EdgeInsets.all(10),
      itemBuilder: (context, index) => GlassContainer(
        opacity: 0.1,
        child: SizedBox(
          height: 100,
          child: Center(
            child: CircularProgressIndicator(
              color: Colors.cyanAccent.withValues(alpha: 0.3),
            ),
          ),
        ),
      ),
    );
  }
}
