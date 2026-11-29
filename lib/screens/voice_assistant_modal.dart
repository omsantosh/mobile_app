import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:shared_preferences/shared_preferences.dart';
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
  bool _isListening = false;
  String _spokenWords = '';
  String _feedbackMessage = 'Tap the microphone and speak your command';
  bool? _lastActionSuccess;
  Map<String, dynamic> _customPhrases = {};
  String _selectedLocale = 'mr_IN'; // Default to Marathi or English
  late AnimationController _animController;

  @override
  void initState() {
    super.initState();
    _speech = stt.SpeechToText();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);
    _loadCustomPhrases();
    // Auto-start listening on modal open
    WidgetsBinding.instance.addPostFrameCallback((_) => _startListening());
  }

  @override
  void dispose() {
    _animController.dispose();
    _speech.stop();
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

  Future<void> _startListening() async {
    final available = await _speech.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          setState(() => _isListening = false);
          if (_spokenWords.isNotEmpty) {
            _executeCommand(_spokenWords);
          }
        }
      },
      onError: (error) {
        setState(() {
          _isListening = false;
          _feedbackMessage = 'Speech recognition error: ${error.errorMsg}';
          _lastActionSuccess = false;
        });
      },
    );

    if (available) {
      setState(() {
        _isListening = true;
        _spokenWords = '';
        _feedbackMessage = 'Listening... Speak naturally';
        _lastActionSuccess = null;
      });

      _speech.listen(
        onResult: (result) {
          setState(() {
            _spokenWords = result.recognizedWords;
          });
        },
        listenFor: const Duration(seconds: 10),
        pauseFor: const Duration(seconds: 2),
        localeId: _selectedLocale,
      );
    } else {
      setState(() {
        _feedbackMessage = 'Speech recognition not available on this device';
        _lastActionSuccess = false;
      });
    }
  }

  void _stopListening() {
    _speech.stop();
    setState(() => _isListening = false);
    if (_spokenWords.isNotEmpty) {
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
        if (result.state == 2) {
          widget.mqttService.toggleRelay(result.channel!);
        } else {
          widget.mqttService.setRelay(result.channel!, result.state!);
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

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      decoration: const BoxDecoration(
        color: Color(0xFF1E222A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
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
          const SizedBox(height: 16),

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
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.add_comment_outlined, color: Colors.tealAccent),
                tooltip: 'Add Custom Voice Phrase',
                onPressed: _showAddCustomPhraseDialog,
              ),
            ],
          ),
          const SizedBox(height: 12),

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
          const SizedBox(height: 16),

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
                    ? Colors.tealAccent.withOpacity(0.5)
                    : Colors.transparent,
              ),
            ),
            child: Text(
              _spokenWords.isEmpty
                  ? (_isListening ? 'Listening for speech...' : 'Press the mic to speak')
                  : '"$_spokenWords"',
              style: TextStyle(
                fontSize: 16,
                fontStyle: FontStyle.italic,
                color: _spokenWords.isEmpty ? Colors.grey : Colors.white,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 20),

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
                    width: 80,
                    height: 80,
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
                      size: 40,
                      color: _isListening ? Colors.black : Colors.white70,
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 20),

          // Feedback Status Message
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_lastActionSuccess != null) ...[
                Icon(
                  _lastActionSuccess! ? Icons.check_circle : Icons.error_outline,
                  color: _lastActionSuccess! ? Colors.greenAccent : Colors.redAccent,
                  size: 20,
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  _feedbackMessage,
                  style: TextStyle(
                    fontSize: 14,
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
          const SizedBox(height: 16),

          // Helpful hints
          const Text(
            'Try: "Turn ON Light 1" • "Switch OFF Fan" • "All OFF" • "Good Night"',
            style: TextStyle(fontSize: 12, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 10),
        ],
      ),
    );
  }
}
