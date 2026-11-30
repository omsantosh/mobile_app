import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/mqtt_service.dart';
import '../services/voice_command_service.dart';
import '../models/device_state.dart';

class VoiceAssistantModal extends StatefulWidget {
  final MqttService mqttService;
  final DeviceState? deviceState;
  final String roomName;

  const VoiceAssistantModal({
    super.key,
    required this.mqttService,
    required this.deviceState,
    required this.roomName,
  });

  static Future<void> show(
    BuildContext context, {
    required MqttService mqttService,
    required DeviceState? deviceState,
    required String roomName,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => VoiceAssistantModal(
        mqttService: mqttService,
        deviceState: deviceState,
        roomName: roomName,
      ),
    );
  }

  @override
  State<VoiceAssistantModal> createState() => _VoiceAssistantModalState();
}

class _VoiceAssistantModalState extends State<VoiceAssistantModal>
    with SingleTickerProviderStateMixin {
  late stt.SpeechToText _speech;
  bool _isSpeechInitialized = false;
  bool _isListening = false;
  String _spokenWords = '';
  String _feedbackMessage = 'Tap the microphone and speak, or type a command';
  bool? _lastActionSuccess;
  String? _lastExecutedText;
  Map<String, dynamic> _customPhrases = {};
  String _selectedLocale = 'mr_IN';
  late AnimationController _animController;
  final TextEditingController _textCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _speech = stt.SpeechToText();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);
    _loadCustomPhrases();
    // Initialize speech with permissions after frame is rendered
    WidgetsBinding.instance.addPostFrameCallback((_) => _initAndStartListening());
  }

  @override
  void dispose() {
    _animController.dispose();
    _textCtrl.dispose();
    try {
      _speech.stop();
    } catch (_) {}
    super.dispose();
  }

  Future<void> _loadCustomPhrases() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLocale = prefs.getString('preferred_voice_locale');
    if (savedLocale != null) {
      _selectedLocale = savedLocale;
    }
    final raw = prefs.getString('custom_voice_phrases');
    if (raw != null) {
      try {
        setState(() {
          _customPhrases = Map<String, dynamic>.from(jsonDecode(raw));
        });
      } catch (e) {
        debugPrint('Error loading custom phrases: $e');
      }
    }
  }

  Future<void> _saveCustomPhrases() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('custom_voice_phrases', jsonEncode(_customPhrases));
  }

  Future<bool> _requestPermissions() async {
    try {
      final micStatus = await Permission.microphone.request();
      if (!micStatus.isGranted) {
        setState(() {
          _feedbackMessage = 'Microphone permission denied. Enable in Settings to use voice.';
          _lastActionSuccess = false;
        });
        return false;
      }

      // On iOS, speech recognition permission is also required
      final speechStatus = await Permission.speech.request();
      if (!speechStatus.isGranted && !speechStatus.isLimited) {
        // Continue if limited or proceed anyway as SpeechToText initializes its own prompt
      }
      return true;
    } catch (e) {
      debugPrint('Permission error: $e');
      return true;
    }
  }

  Future<void> _initAndStartListening() async {
    final hasPerm = await _requestPermissions();
    if (!hasPerm) return;

    if (!_isSpeechInitialized) {
      try {
        _isSpeechInitialized = await _speech.initialize(
          onStatus: (status) {
            debugPrint('Speech status: $status');
            if (status == 'done' || status == 'notListening') {
              setState(() => _isListening = false);
              if (_spokenWords.trim().isNotEmpty && _lastExecutedText != _spokenWords.trim()) {
                _executeCommand(_spokenWords);
              }
            }
          },
          onError: (error) {
            debugPrint('Speech error: ${error.errorMsg}');
            setState(() {
              _isListening = false;
              if (error.errorMsg.contains('error_no_match') || error.errorMsg.contains('timeout')) {
                _feedbackMessage = 'No speech heard. Tap mic to try again or type below.';
              } else {
                _feedbackMessage = 'Mic error: ${error.errorMsg}. You can type below!';
              }
              _lastActionSuccess = false;
            });
          },
        );
      } catch (e) {
        debugPrint('Speech initialize exception: $e');
        _isSpeechInitialized = false;
      }
    }

    if (_isSpeechInitialized) {
      _startListening();
    } else {
      setState(() {
        _feedbackMessage = 'Speech recognition initializing... You can also type commands below!';
      });
    }
  }

  Future<void> _startListening() async {
    if (!_isSpeechInitialized) {
      await _initAndStartListening();
      return;
    }

    // Determine best available locale on device
    String effectiveLocale = _selectedLocale;
    try {
      final locales = await _speech.locales();
      final ids = locales.map((l) => l.localeId).toList();
      final match = ids.any((id) =>
          id.toLowerCase() == _selectedLocale.toLowerCase() ||
          id.toLowerCase().replaceAll('-', '_') == _selectedLocale.toLowerCase().replaceAll('-', '_'));
      if (!match && ids.isNotEmpty) {
        // Fallback to Indian English, Hindi, or first available system locale
        final fallback = ids.firstWhere(
          (id) => id.contains('en_IN') || id.contains('en-IN') || id.contains('hi_IN') || id.contains('hi-IN'),
          orElse: () => ids.first,
        );
        effectiveLocale = fallback;
      }
    } catch (_) {}

    setState(() {
      _isListening = true;
      _spokenWords = '';
      _lastExecutedText = null;
      _feedbackMessage = 'Listening... Speak your command now';
      _lastActionSuccess = null;
    });

    try {
      await _speech.listen(
        onResult: (result) {
          setState(() {
            _spokenWords = result.recognizedWords;
          });
          // Execute immediately on final result
          if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
            if (_lastExecutedText != result.recognizedWords.trim()) {
              _executeCommand(result.recognizedWords);
            }
          }
        },
        listenFor: const Duration(seconds: 12),
        pauseFor: const Duration(seconds: 3),
        localeId: effectiveLocale,
        listenMode: stt.ListenMode.confirmation,
        cancelOnError: false,
        partialResults: true,
      );
    } catch (e) {
      setState(() {
        _isListening = false;
        _feedbackMessage = 'Listen error: $e';
      });
    }
  }

  void _stopListening() {
    try {
      _speech.stop();
    } catch (_) {}
    setState(() => _isListening = false);
    if (_spokenWords.trim().isNotEmpty && _lastExecutedText != _spokenWords.trim()) {
      _executeCommand(_spokenWords);
    }
  }

  void _switchLocale(String newLocale) async {
    if (_selectedLocale == newLocale) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('preferred_voice_locale', newLocale);
    setState(() {
      _selectedLocale = newLocale;
      _spokenWords = '';
      _feedbackMessage = 'Language set to ${newLocale == 'mr_IN' ? 'मराठी (Marathi)' : (newLocale == 'hi_IN' ? 'हिंदी (Hindi)' : 'English')}';
    });
    if (_isListening) {
      _speech.stop();
      _startListening();
    }
  }

  void _executeCommand(String text) {
    if (text.trim().isEmpty) return;
    _lastExecutedText = text.trim();

    final relayNames = widget.deviceState?.relayNames ??
        ['Relay 1', 'Relay 2', 'Relay 3', 'Relay 4'];
    final totalChannels = widget.deviceState?.relayStates.length ?? 4;

    final result = VoiceCommandParser.parse(
      rawSpokenText: text,
      relayNames: relayNames,
      totalChannels: totalChannels,
      customPhrases: _customPhrases,
    );

    setState(() {
      _feedbackMessage = result.message;
      _lastActionSuccess = result.success;
    });

    if (result.success) {
      if (result.actionType == VoiceActionType.singleRelay &&
          result.channel != null &&
          result.state != null) {
        final channelNum = result.channel! + 1; // 1-based channel (1..8) for ESP32 & MQTT
        if (result.state == 2) {
          widget.mqttService.toggleRelay(channelNum);
        } else {
          widget.mqttService.setRelay(channelNum, result.state!);
        }
      } else if (result.actionType == VoiceActionType.masterAll &&
          result.state != null) {
        widget.mqttService.setAllRelays(result.state!);
      }

      // Auto dismiss after 2 seconds on success
      Future.delayed(const Duration(milliseconds: 2200), () {
        if (mounted) Navigator.pop(context);
      });
    }
  }

  void _showAddCustomPhraseDialog() {
    final phraseCtrl = TextEditingController();
    int selectedAction = 0; // 0 = Turn OFF All, 1 = Turn ON All

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Add Custom Voice Trigger'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: phraseCtrl,
                decoration: const InputDecoration(
                  labelText: 'When I say...',
                  hintText: 'e.g., Party Mode, Sone Jao, Chill Time',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              const Text('Execute Action:', style: TextStyle(fontWeight: FontWeight.bold)),
              RadioListTile<int>(
                title: const Text('Turn OFF All Switches (Good Night)'),
                value: 0,
                groupValue: selectedAction,
                onChanged: (v) => setDlgState(() => selectedAction = v!),
              ),
              RadioListTile<int>(
                title: const Text('Turn ON All Switches (Welcome Home)'),
                value: 1,
                groupValue: selectedAction,
                onChanged: (v) => setDlgState(() => selectedAction = v!),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final phrase = phraseCtrl.text.trim();
                if (phrase.isNotEmpty) {
                  setState(() {
                    _customPhrases[phrase] = selectedAction;
                  });
                  _saveCustomPhrases();
                  Navigator.pop(ctx);
                }
              },
              child: const Text('Save Trigger'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLanguageChip(String label, String localeCode) {
    final isSelected = _selectedLocale == localeCode;
    return GestureDetector(
      onTap: () => _switchLocale(localeCode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? Colors.tealAccent : Colors.white10,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? Colors.tealAccent : Colors.white24,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.black : Colors.white70,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  Widget _buildQuickChip(String label, String command) {
    return ActionChip(
      label: Text(label, style: const TextStyle(fontSize: 12, color: Colors.white)),
      backgroundColor: Colors.white12,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      onPressed: () {
        setState(() => _spokenWords = command);
        _executeCommand(command);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + bottomInset),
      decoration: const BoxDecoration(
        color: Color(0xFF1E222A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag handle
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.withOpacity(0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),

            // Header
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.mic, color: Colors.tealAccent, size: 24),
                    const SizedBox(width: 8),
                    Text(
                      'Voice Assistant • ${widget.roomName}',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: const Icon(Icons.add_comment_outlined, color: Colors.tealAccent, size: 22),
                  tooltip: 'Add Custom Voice Phrase',
                  onPressed: _showAddCustomPhraseDialog,
                ),
              ],
            ),
            const SizedBox(height: 10),

            // Language Selector Chips (Marathi, Hindi, English)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildLanguageChip('मराठी', 'mr_IN'),
                const SizedBox(width: 8),
                _buildLanguageChip('हिंदी', 'hi_IN'),
                const SizedBox(width: 8),
                _buildLanguageChip('English', 'en_IN'),
              ],
            ),
            const SizedBox(height: 14),

            // Live Transcription
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              width: double.infinity,
              constraints: const BoxConstraints(minHeight: 50),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.3),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _isListening
                      ? Colors.tealAccent.withOpacity(0.6)
                      : Colors.transparent,
                ),
              ),
              child: Text(
                _spokenWords.isEmpty
                    ? (_isListening ? 'Listening for speech...' : 'Tap the mic or type command below')
                    : '"$_spokenWords"',
                style: TextStyle(
                  fontSize: 16,
                  fontStyle: FontStyle.italic,
                  color: _spokenWords.isEmpty ? Colors.grey : Colors.white,
                ),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 16),

            // Glowing Mic Button
            GestureDetector(
              onTap: _isListening ? _stopListening : _startListening,
              child: AnimatedBuilder(
                animation: _animController,
                builder: (context, child) {
                  final scale = _isListening ? 1.0 + (_animController.value * 0.15) : 1.0;
                  return Transform.scale(
                    scale: scale,
                    child: Container(
                      width: 76,
                      height: 76,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: _isListening
                              ? [Colors.tealAccent, Colors.cyan]
                              : [Colors.grey.shade700, Colors.grey.shade800],
                        ),
                        boxShadow: _isListening
                            ? [
                                BoxShadow(
                                  color: Colors.tealAccent.withOpacity(0.4),
                                  blurRadius: 20,
                                  spreadRadius: 4,
                                )
                              ]
                            : [],
                      ),
                      child: Icon(
                        _isListening ? Icons.mic : Icons.mic_none,
                        size: 38,
                        color: _isListening ? Colors.black : Colors.white70,
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),

            // Feedback Status Message
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_lastActionSuccess != null) ...[
                  Icon(
                    _lastActionSuccess! ? Icons.check_circle : Icons.error_outline,
                    color: _lastActionSuccess! ? Colors.greenAccent : Colors.redAccent,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    _feedbackMessage,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _lastActionSuccess == true
                          ? Colors.greenAccent
                          : (_lastActionSuccess == false
                              ? Colors.redAccent
                              : Colors.white70),
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Quick One-Tap Action Chips
            Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.center,
              children: [
                _buildQuickChip('💡 सर्व चालू (All ON)', 'सर्व चालू करा'),
                _buildQuickChip('🌑 सर्व बंद (All OFF)', 'सर्व बंद करा'),
                _buildQuickChip('⚡ लाईट १ चालू', 'लाइट 1 चालू करा'),
                _buildQuickChip('🔌 लाईट १ बंद', 'लाइट 1 बंद करा'),
                _buildQuickChip('🔄 Toggle 2', 'toggle 2'),
              ],
            ),
            const SizedBox(height: 14),

            // Direct Text Input Field (Works 100% of the time, offline or online)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Type: "Light 1 ON", "सर्व बंद करा"...',
                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                      filled: true,
                      fillColor: Colors.black26,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onSubmitted: (val) {
                      if (val.trim().isNotEmpty) {
                        setState(() => _spokenWords = val.trim());
                        _executeCommand(val.trim());
                        _textCtrl.clear();
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.send_rounded, color: Colors.tealAccent),
                  onPressed: () {
                    final val = _textCtrl.text.trim();
                    if (val.isNotEmpty) {
                      setState(() => _spokenWords = val);
                      _executeCommand(val);
                      _textCtrl.clear();
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
