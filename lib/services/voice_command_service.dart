class VoiceCommandResult {
  final bool success;
  final String message;
  final VoiceActionType actionType;
  final int? channel;
  final int? state; // 0 = OFF, 1 = ON, 2 = TOGGLE

  VoiceCommandResult({
    required this.success,
    required this.message,
    required this.actionType,
    this.channel,
    this.state,
  });
}

enum VoiceActionType {
  singleRelay,
  masterAll,
  customScene,
  unknown,
}

class VoiceCommandParser {
  // Number words mapping (English, Hindi, Marathi, digits & Devanagari)
  static final Map<String, int> _numberMap = {
    // 1
    '1': 0, '१': 0, 'one': 0, 'first': 0, 'ek': 0, 'pehla': 0, 'पहिला': 0, 'पहिली': 0, 'एक': 0, 'pahila': 0, 'pahili': 0,
    // 2
    '2': 1, '२': 1, 'two': 1, 'second': 1, 'do': 1, 'doosra': 1, 'दोन': 1, 'don': 1, 'dusra': 1, 'dusri': 1, 'दुसरा': 1, 'दुसरी': 1,
    // 3
    '3': 2, '३': 2, 'three': 2, 'third': 2, 'teen': 2, 'teesra': 2, 'तीन': 2, 'tisra': 2, 'tisri': 2, 'तिसरा': 2, 'तिसरी': 2,
    // 4
    '4': 3, '४': 3, 'four': 3, 'fourth': 3, 'char': 3, 'chautha': 3, 'चार': 3, 'chaar': 3, 'chauthi': 3, 'चौथा': 3, 'चौथी': 3,
    // 5
    '5': 4, '५': 4, 'five': 4, 'fifth': 4, 'paanch': 4, 'panch': 4, 'पाच': 4, 'pach': 4, 'paach': 4, 'pachva': 4, 'पाचवा': 4, 'पाचवी': 4,
    // 6
    '6': 5, '६': 5, 'six': 5, 'sixth': 5, 'chhe': 5, 'che': 5, 'सहा': 5, 'saha': 5, 'sahava': 5, 'सहावा': 5, 'सहावी': 5,
    // 7
    '7': 6, '७': 6, 'seven': 6, 'seventh': 6, 'saat': 6, 'सात': 6, 'sat': 6, 'satva': 6, 'सातवा': 6, 'सातवी': 6,
    // 8
    '8': 7, '८': 7, 'eight': 7, 'eighth': 7, 'aath': 7, 'आठ': 7, 'aathva': 7, 'आठवा': 7, 'आठवी': 7,
  };

  static VoiceCommandResult parse({
    required String rawSpokenText,
    required List<String> relayNames,
    required int totalChannels,
    Map<String, dynamic>? customPhrases,
  }) {
    final text = rawSpokenText.trim().toLowerCase();

    if (text.isEmpty) {
      return VoiceCommandResult(
        success: false,
        message: 'No voice input detected',
        actionType: VoiceActionType.unknown,
      );
    }

    // 1. Check User-Fed Custom Voice Phrases First
    if (customPhrases != null && customPhrases.isNotEmpty) {
      for (final entry in customPhrases.entries) {
        final phrase = entry.key.trim().toLowerCase();
        if (text.contains(phrase) || phrase.contains(text)) {
          final action = entry.value;
          return VoiceCommandResult(
            success: true,
            message: 'Executing custom trigger: "${entry.key}"',
            actionType: VoiceActionType.customScene,
            state: action is int ? action : 1,
          );
        }
      }
    }

    // 2. Check Master All Commands
    final isMasterOff = text.contains('all off') ||
        text.contains('turn off all') ||
        text.contains('everything off') ||
        text.contains('sab band') ||
        text.contains('sab off') ||
        text.contains('सगळे बंद') ||
        text.contains('सर्व बंद') ||
        text.contains('सगळं बंद') ||
        text.contains('sagale band') ||
        text.contains('sarva band') ||
        text.contains('sagla band') ||
        text.contains('सगळे ऑफ') ||
        text.contains('sagale off') ||
        text.contains('good night') ||
        text.contains('sone jao') ||
        text.contains('zopaychi vel');

    if (isMasterOff) {
      return VoiceCommandResult(
        success: true,
        message: 'Turning OFF all switches (सर्व बंद केले)',
        actionType: VoiceActionType.masterAll,
        state: 0,
      );
    }

    final isMasterOn = text.contains('all on') ||
        text.contains('turn on all') ||
        text.contains('everything on') ||
        text.contains('sab on') ||
        text.contains('sab chalu') ||
        text.contains('सगळे चालू') ||
        text.contains('सर्व चालू') ||
        text.contains('सगळं चालू') ||
        text.contains('sagale chalu') ||
        text.contains('sarva chalu') ||
        text.contains('sagla chalu') ||
        text.contains('सगळे ऑन') ||
        text.contains('sagale on') ||
        text.contains('all lights on');

    if (isMasterOn) {
      return VoiceCommandResult(
        success: true,
        message: 'Turning ON all switches (सर्व चालू केले)',
        actionType: VoiceActionType.masterAll,
        state: 1,
      );
    }

    // 3. Determine Desired State (ON vs OFF vs TOGGLE)
    int? targetState;
    final hasOnKeyword = text.contains('turn on') ||
        text.contains('switch on') ||
        text.contains('chalu') ||
        text.contains('चालू') ||
        text.contains('सुरू') ||
        text.contains('suru') ||
        text.contains('ऑन') ||
        text.contains('lava') ||
        text.contains('लावा') ||
        text.contains('start') ||
        text.contains('open') ||
        text.contains('lagao') ||
        RegExp(r'\bon\b').hasMatch(text);

    final hasOffKeyword = text.contains('turn off') ||
        text.contains('switch off') ||
        text.contains('band') ||
        text.contains('बंद') ||
        text.contains('विझवा') ||
        text.contains('थांबवा') ||
        text.contains('ऑफ') ||
        text.contains('vijhva') ||
        text.contains('vijwa') ||
        text.contains('thambva') ||
        text.contains('stop') ||
        text.contains('close') ||
        text.contains('hatao') ||
        RegExp(r'\boff\b').hasMatch(text);

    if (hasOnKeyword && !hasOffKeyword) {
      targetState = 1;
    } else if (hasOffKeyword && !hasOnKeyword) {
      targetState = 0;
    } else if (text.contains('toggle') || text.contains('ulta') || text.contains('बदला')) {
      targetState = 2;
    }

    // 4. Match Relay by Name or Number
    int? matchedChannel;

    // Check custom appliance names first (e.g., "fan", "ac", "geyser", "light 1", "पंखा", "लाईट", "लाइट")
    for (int i = 0; i < relayNames.length && i < totalChannels; i++) {
      final name = relayNames[i].trim().toLowerCase();
      if (name.isNotEmpty && (text.contains(name) || name.contains(text))) {
        matchedChannel = i;
        break;
      }
    }

    // Direct digit matching (1-8 and Devanagari १-८)
    if (matchedChannel == null) {
      final digitMatch = RegExp(r'[1-8१-८]').firstMatch(text);
      if (digitMatch != null) {
        final d = digitMatch.group(0)!;
        final ch = _numberMap[d];
        if (ch != null && ch < totalChannels) {
          matchedChannel = ch;
        }
      }
    }

    // Number words matching (e.g., "first", "second", "पहिला", "दुसरा", "एक", "दोन")
    if (matchedChannel == null) {
      for (final entry in _numberMap.entries) {
        final word = entry.key;
        if (text.contains(word)) {
          final ch = entry.value;
          if (ch < totalChannels) {
            matchedChannel = ch;
            break;
          }
        }
      }
    }

    // 5. Finalize Action
    if (matchedChannel != null) {
      final channelName = matchedChannel < relayNames.length
          ? relayNames[matchedChannel]
          : 'Relay ${matchedChannel + 1}';

      // Default to toggle if state wasn't explicitly stated
      targetState ??= 2;

      final stateStr = (targetState == 1)
          ? 'ON'
          : (targetState == 0 ? 'OFF' : 'Toggled');

      return VoiceCommandResult(
        success: true,
        message: 'Turned $stateStr $channelName',
        actionType: VoiceActionType.singleRelay,
        channel: matchedChannel,
        state: targetState,
      );
    }

    return VoiceCommandResult(
      success: false,
      message: 'Could not recognize target appliance. Try: "Turn ON Light 1" or "All OFF"',
      actionType: VoiceActionType.unknown,
    );
  }
}
