import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import '../models/device_state.dart';

class FirmwareUpdateScreen extends StatefulWidget {
  final String deviceId;
  final String roomName;
  final DeviceState? deviceState;

  const FirmwareUpdateScreen({
    super.key,
    required this.deviceId,
    required this.roomName,
    this.deviceState,
  });

  @override
  State<FirmwareUpdateScreen> createState() => _FirmwareUpdateScreenState();
}

class _FirmwareUpdateScreenState extends State<FirmwareUpdateScreen> {
  late TextEditingController _ipController;
  PlatformFile? _selectedFile;
  bool _isUploading = false;
  double _uploadProgress = 0.0;
  String _statusMessage = 'Select a firmware .bin file to begin';
  bool _isSuccess = false;
  int _rebootCountdown = 6;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    // Pre-populate with device IP if known, otherwise fallback to mDNS hostname
    String initialIp = '';
    if (widget.deviceState != null && widget.deviceState!.ip.isNotEmpty) {
      initialIp = widget.deviceState!.ip;
    } else {
      initialIp = 'thalesmart.local';
    }
    _ipController = TextEditingController(text: initialIp);
  }

  @override
  void dispose() {
    _ipController.dispose();
    _countdownTimer?.cancel();
    super.dispose();
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['bin'],
      );

      if (result != null && result.files.isNotEmpty) {
        setState(() {
          _selectedFile = result.files.first;
          _statusMessage = 'Ready to flash ${_selectedFile!.name}';
          _uploadProgress = 0.0;
          _isSuccess = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error selecting file: $e')),
      );
    }
  }

  Future<void> _startFirmwareUpload() async {
    if (_selectedFile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select a firmware .bin file first')),
      );
      return;
    }

    final targetHost = _ipController.text.trim();
    if (targetHost.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid IP address or hostname')),
      );
      return;
    }

    setState(() {
      _isUploading = true;
      _uploadProgress = 0.0;
      _statusMessage = 'Connecting to ThaleSmart Controller at $targetHost...';
    });

    try {
      final uri = Uri.parse('http://$targetHost/update');
      final request = http.MultipartRequest('POST', uri);

      final filePath = _selectedFile!.path;
      if (filePath == null) {
        throw Exception('Cannot read file path. Please select again.');
      }

      final file = File(filePath);
      final totalBytes = await file.length();
      int bytesSent = 0;

      // Stream file with progress reporting
      final fileStream = file.openRead();
      final progressStream = fileStream.transform(
        StreamTransformer<List<int>, List<int>>.fromHandlers(
          handleData: (data, sink) {
            bytesSent += data.length;
            sink.add(data);
            if (mounted) {
              setState(() {
                _uploadProgress = bytesSent / totalBytes;
                final sentKb = (bytesSent / 1024).toStringAsFixed(0);
                final totalKb = (totalBytes / 1024).toStringAsFixed(0);
                _statusMessage =
                    'Uploading: ${(_uploadProgress * 100).toStringAsFixed(0)}% ($sentKb / $totalKb KB)';
              });
            }
          },
        ),
      );

      final multipartFile = http.MultipartFile(
        'update',
        progressStream,
        totalBytes,
        filename: _selectedFile!.name,
      );

      request.files.add(multipartFile);

      final streamedResponse = await request.send().timeout(
        const Duration(minutes: 2),
        onTimeout: () {
          throw TimeoutException('Upload timed out. Check device Wi-Fi connection.');
        },
      );

      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200) {
        setState(() {
          _isUploading = false;
          _uploadProgress = 1.0;
          _isSuccess = true;
          _statusMessage = '✅ Firmware flashed successfully! Controller is rebooting...';
        });

        _startRebootCountdown();
      } else {
        setState(() {
          _isUploading = false;
          _statusMessage = '❌ Update failed (HTTP ${response.statusCode}): ${response.body}';
        });
      }
    } catch (e) {
      setState(() {
        _isUploading = false;
        _statusMessage = '❌ Upload error: $e\n\nEnsure phone and controller are on the same Wi-Fi.';
      });
    }
  }

  void _startRebootCountdown() {
    _rebootCountdown = 6;
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          _rebootCountdown--;
        });
        if (_rebootCountdown <= 0) {
          timer.cancel();
          _showCompletionDialog();
        }
      }
    });
  }

  void _showCompletionDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.check_circle, color: Colors.greenAccent),
            SizedBox(width: 8),
            Text('Update Complete!'),
          ],
        ),
        content: Text(
          'Your ${widget.roomName} controller has restarted with the new firmware and is ready for use.',
        ),
        actions: [
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              Navigator.pop(context); // Return to Dashboard
            },
            child: const Text('Back to Dashboard'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasFile = _selectedFile != null;
    final fileSizeMb = hasFile ? (_selectedFile!.size / (1024 * 1024)).toStringAsFixed(2) : '0';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Firmware Update (OTA)'),
        elevation: 1,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Target Controller Card
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(18.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.developer_board, color: Colors.tealAccent, size: 28),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.roomName,
                                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                              ),
                              Text(
                                widget.deviceId,
                                style: const TextStyle(color: Colors.grey, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.green.withOpacity(0.2),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.green),
                          ),
                          child: const Text(
                            'OTA Ready',
                            style: TextStyle(color: Colors.greenAccent, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 28),
                    // IP Address / Hostname Input
                    TextField(
                      controller: _ipController,
                      enabled: !_isUploading,
                      decoration: const InputDecoration(
                        labelText: 'Controller Wi-Fi IP / Hostname',
                        hintText: '192.168.1.xxx or thalesmart.local',
                        prefixIcon: Icon(Icons.wifi),
                        border: OutlineInputBorder(),
                        isDense: true,
                        helperText: 'Auto-detected from device telemetry',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // File Selection Card
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(18.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Select Firmware Binary (.bin)',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Choose the compiled firmware.bin file exported from Arduino IDE or PlatformIO.',
                      style: TextStyle(color: Colors.grey, fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                    if (hasFile) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.teal.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.teal.withOpacity(0.4)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.insert_drive_file, color: Colors.tealAccent, size: 32),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _selectedFile!.name,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '$fileSizeMb MB',
                                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                            if (!_isUploading)
                              IconButton(
                                icon: const Icon(Icons.close, color: Colors.redAccent),
                                onPressed: () {
                                  setState(() {
                                    _selectedFile = null;
                                    _statusMessage = 'Select a firmware .bin file to begin';
                                  });
                                },
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    OutlinedButton.icon(
                      onPressed: _isUploading ? null : _pickFile,
                      icon: const Icon(Icons.file_upload_outlined),
                      label: Text(hasFile ? 'Choose Different .bin File' : 'Browse .bin File from Phone'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Progress & Status Card
            Card(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Padding(
                padding: const EdgeInsets.all(18.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Update Progress',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        Text(
                          '${(_uploadProgress * 100).toStringAsFixed(0)}%',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.tealAccent,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: _uploadProgress,
                        minHeight: 12,
                        backgroundColor: Colors.grey.withOpacity(0.2),
                        valueColor: const AlwaysStoppedAnimation<Color>(Colors.tealAccent),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _statusMessage,
                      style: TextStyle(
                        fontSize: 13,
                        color: _isSuccess
                            ? Colors.greenAccent
                            : (_isUploading ? Colors.tealAccent : Colors.grey),
                        height: 1.4,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    if (_isSuccess && _rebootCountdown > 0) ...[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Reconnecting in $_rebootCountdown seconds...',
                            style: const TextStyle(fontSize: 13, color: Colors.orangeAccent),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),

            // Upload Button
            ElevatedButton.icon(
              onPressed: (_isUploading || !hasFile) ? null : _startFirmwareUpload,
              icon: _isUploading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                    )
                  : const Icon(Icons.system_update_alt_rounded),
              label: Text(
                _isUploading ? 'Flashing Firmware...' : '🚀 Flash Firmware to Controller',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.tealAccent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                elevation: 3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
