// ignore_for_file: deprecated_member_use

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:syncfusion_flutter_pdfviewer/pdfviewer.dart';

// Import InsightItem from main.dart
import 'main.dart';

class ProposalBuilderScreen extends StatefulWidget {
  final String filename;
  final List<InsightItem> originalAnalysis;

  const ProposalBuilderScreen({
    super.key,
    required this.filename,
    required this.originalAnalysis,
  });

  @override
  State<ProposalBuilderScreen> createState() => _ProposalBuilderScreenState();
}

class _ProposalBuilderScreenState extends State<ProposalBuilderScreen>
    with SingleTickerProviderStateMixin {
  // Layout Variables
  double _leftPanelWidthRatio = 0.50;

  // State Variables
  bool _isLoading = false;
  String _statusMessage = "";
  Uint8List? _pdfBytes; // Stores the PDF for preview

  // Controllers
  late TextEditingController _editorController;
  final PdfViewerController _pdfViewerController = PdfViewerController();
  late AnimationController _animController;

  // Backend Endpoint
  // Ensure this matches your FastAPI route (Use 10.0.2.2 for Android Emulator)
  final String _apiUrl = "http://127.0.0.1:8000/generate-proposal";

  @override
  void initState() {
    super.initState();

    // 1. Initialize Animation for Glowing Orbs
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat(reverse: true);

    // 2. Pre-fill Editor with Analysis Data
    _editorController = TextEditingController();
    _initializeEditorContent();
  }

  void _initializeEditorContent() {
    StringBuffer buffer = StringBuffer();
    buffer.writeln("# PROPOSAL FOR: ${widget.filename.toUpperCase()}");
    buffer.writeln("\n## EXECUTIVE SUMMARY");
    buffer.writeln("[AI is generating context...]");

    for (var item in widget.originalAnalysis) {
      buffer.writeln("\n## ${item.section.toUpperCase()}");
      // Clean up the text a bit
      String content = item.details.isNotEmpty ? item.details : item.quote;
      buffer.writeln(content);
    }

    _editorController.text = buffer.toString();
  }

  @override
  void dispose() {
    _editorController.dispose();
    _animController.dispose();
    super.dispose();
  }

  // --- LOGIC: GENERATE PDF (COMPILE) ---
  Future<void> _compileProposal() async {
    setState(() {
      _isLoading = true;
      _statusMessage = "Compiling Proposal...";
    });

    try {
      final response = await http
          .post(
            Uri.parse(_apiUrl),
            headers: {"Content-Type": "application/json"},
            body: jsonEncode({
              "rfp_analysis_text": _editorController.text,
              "filename": widget.filename,
            }),
          )
          .timeout(const Duration(minutes: 5));

      if (response.statusCode == 200) {
        setState(() {
          _pdfBytes = response.bodyBytes; // Update Preview
          _isLoading = false;
          _statusMessage = "";
        });
        _showSnackbar("Preview Updated!", Colors.greenAccent);
      } else {
        _showError("Server Error: ${response.statusCode}");
      }
    } catch (e) {
      _showError("Connection Failed: $e");
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // --- LOGIC: DOWNLOAD PDF FILE ---
  Future<void> _downloadFile() async {
    if (_pdfBytes == null) {
      _showSnackbar("Please compile the document first!", Colors.orangeAccent);
      return;
    }

    try {
      Directory? downloadDir;
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        downloadDir = await getDownloadsDirectory();
      } else {
        downloadDir = await getApplicationDocumentsDirectory();
      }

      downloadDir ??= await getApplicationDocumentsDirectory();

      final String filePath =
          '${downloadDir.path}/Proposal_${DateTime.now().millisecondsSinceEpoch}.pdf';
      final File file = File(filePath);
      await file.writeAsBytes(_pdfBytes!);

      _showSnackbar("Saved to: $filePath", Colors.cyanAccent);
    } catch (e) {
      _showError("Save Failed: $e");
    }
  }

  void _showError(String msg) {
    setState(() {
      _isLoading = false;
      _statusMessage = "Error";
    });
    _showSnackbar(msg, Colors.redAccent);
  }

  void _showSnackbar(String msg, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: const TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.bold,
          ),
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        width: 400,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(50)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Cyber Blue Theme Colors
    const bgDark = Color(0xFF0B0F19);
    const primaryBlue = Color(0xFF00C6FF);
    const secondaryBlue = Color(0xFF0072FF);

    return Scaffold(
      backgroundColor: bgDark,
      body: Stack(
        children: [
          // 1. ANIMATED BACKGROUND ORBS
          Positioned(
            top: -100,
            left: -100,
            child: AnimatedBuilder(
              animation: _animController,
              builder: (context, _) => _buildGlowingOrb(
                primaryBlue,
                1.0 + (_animController.value * 0.2),
              ),
            ),
          ),
          Positioned(
            bottom: -100,
            right: -100,
            child: AnimatedBuilder(
              animation: _animController,
              builder: (context, _) => _buildGlowingOrb(
                secondaryBlue,
                1.2 - (_animController.value * 0.2),
              ),
            ),
          ),

          // 2. MAIN GLASS CONTENT
          Column(
            children: [
              // --- APP BAR ---
              _buildAppBar(),

              // --- SPLIT SCREEN BODY ---
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12.0),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      double totalWidth = constraints.maxWidth;
                      double leftWidth = totalWidth * _leftPanelWidthRatio;
                      double rightWidth = totalWidth - leftWidth;

                      return Row(
                        children: [
                          // --- LEFT PANEL: EDITOR ---
                          SizedBox(
                            width: leftWidth,
                            child: Column(
                              children: [
                                _buildPanelHeader(
                                  "MARKDOWN EDITOR",
                                  Icons.edit_note,
                                ),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: GlassContainer(
                                    width: double.infinity,
                                    opacity: 0.05,
                                    child: TextField(
                                      controller: _editorController,
                                      maxLines: null,
                                      expands: true,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontFamily: 'Courier',
                                        fontSize: 14,
                                        height: 1.5,
                                      ),
                                      decoration: const InputDecoration(
                                        border: InputBorder.none,
                                        contentPadding: EdgeInsets.all(20),
                                        hintText:
                                            "Write your proposal content here...",
                                        hintStyle: TextStyle(
                                          color: Colors.white24,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // --- DRAG HANDLE ---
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
                              width: 16,
                              color: Colors.transparent,
                              child: Center(
                                child: Container(
                                  height: 60,
                                  width: 4,
                                  decoration: BoxDecoration(
                                    color: primaryBlue.withOpacity(0.5),
                                    borderRadius: BorderRadius.circular(2),
                                    boxShadow: [
                                      BoxShadow(
                                        color: primaryBlue,
                                        blurRadius: 10,
                                        spreadRadius: 1,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),

                          // --- RIGHT PANEL: PREVIEW ---
                          SizedBox(
                            width: rightWidth - 16, // Adjust for handle
                            child: Column(
                              children: [
                                _buildPanelHeader(
                                  "LIVE PREVIEW",
                                  Icons.picture_as_pdf,
                                ),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: GlassContainer(
                                    width: double.infinity,
                                    opacity: 0.05,
                                    padding: EdgeInsets
                                        .zero, // Remove padding for full PDF view
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(16),
                                      child: _isLoading
                                          ? Center(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const CircularProgressIndicator(
                                                    color: Color(0xFF00C6FF),
                                                  ),
                                                  const SizedBox(height: 20),
                                                  Text(
                                                    _statusMessage,
                                                    style: const TextStyle(
                                                      color: Colors.white70,
                                                      letterSpacing: 1.2,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            )
                                          : _pdfBytes != null
                                          ? SfPdfViewer.memory(
                                              _pdfBytes!,
                                              controller: _pdfViewerController,
                                              // backgroundColor removed (was causing error)
                                            )
                                          : const Center(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons.auto_awesome_motion,
                                                    size: 60,
                                                    color: Colors.white10,
                                                  ),
                                                  SizedBox(height: 20),
                                                  Text(
                                                    "Click 'Refresh' to Compile PDF",
                                                    style: TextStyle(
                                                      color: Colors.white30,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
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
            ],
          ),
        ],
      ),
    );
  }

  // --- WIDGETS ---

  Widget _buildAppBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white70),
            onPressed: () => Navigator.pop(context),
          ),
          const SizedBox(width: 10),
          const Text(
            "PROPOSAL ARCHITECT",
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.white,
              letterSpacing: 2,
            ),
          ),
          const Spacer(),
          // COMPILE BUTTON
          _buildActionButton(
            icon: Icons.refresh,
            label: "COMPILE",
            color: const Color(0xFF00C6FF),
            onTap: _compileProposal,
          ),
          const SizedBox(width: 15),
          // DOWNLOAD BUTTON
          _buildActionButton(
            icon: Icons.download,
            label: "EXPORT",
            color: const Color(0xFF0072FF),
            onTap: _downloadFile,
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(30),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: color.withOpacity(0.2),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: color.withOpacity(0.5)),
          boxShadow: [
            BoxShadow(
              color: color.withOpacity(0.1),
              blurRadius: 10,
              spreadRadius: 1,
            ),
          ],
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPanelHeader(String title, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withOpacity(0.05)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: Colors.white54),
          const SizedBox(width: 10),
          Text(
            title,
            style: const TextStyle(
              color: Colors.white70,
              fontWeight: FontWeight.bold,
              fontSize: 12,
              letterSpacing: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGlowingOrb(Color color, double scale) {
    return Transform.scale(
      scale: scale,
      child: Container(
        width: 400,
        height: 400,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withOpacity(0.15),
          boxShadow: [
            BoxShadow(
              color: color.withOpacity(0.4),
              blurRadius: 100,
              spreadRadius: 20,
            ),
          ],
        ),
      ),
    );
  }
}
