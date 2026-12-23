import 'dart:io';

abstract class SttProvider {
  Future<String> transcribe(File audioFile);
}

class MockSttProvider implements SttProvider {
  bool shouldFail;
  final Duration delay;

  MockSttProvider({
    this.shouldFail = false,
    this.delay = const Duration(seconds: 2),
  });

  @override
  Future<String> transcribe(File audioFile) async {
    await Future<void>.delayed(delay);

    if (shouldFail) {
      throw Exception('Mock STT error: failed to transcribe audio.');
    }

    return _kMockUnderCutoffTranscript;
  }
}

const String _kMockUnderCutoffTranscript = '''
Speaker 1: Assalam-o-Alaikum sab ko, okay let's start, Bilal abhi join kar raha hai shayad?
Speaker 2: Haan usne WhatsApp pe message kiya tha ke traffic mein phansa hua hai, 5 minute mein aata hai.
Speaker 1: Chalein start karte hain. Sab se pehle checkout flow ke bugs ki baat karte hain.
Speaker 3: Promo code wala bug jo tha iOS build 2.4 pe, main ne fix push kar diya hai lekin review pending hai.
Speaker 1: Okay great, Saad tum aaj shaam tak PR review kar loge?
Speaker 2: Kal subah 11 baje tak kar dunga, pakka.
Speaker 1: Is release mein Redis retry queue skip karenge, just log failed webhooks to Sentry.
Speaker 3: Staging server slow chal raha hai, database logs bhar gaye hain. Kisi ko cleanup script chalani paregi.
Speaker 1: Isko backlog mein daal ke rakhte hain, abhi unassigned hai.
Speaker 1: Let's push dark mode to next Wednesday instead. Bilal tum marketing ko aaj inform kar dena.
Speaker 3: Client ne invoice PDF ka font change karne ko bola hai — Arial ki jagah Inter.
Speaker 1: Usman tum yeh dekh lena, deadline abhi confirm nahi hai jab client brand kit bhejega tab dekhenge.
Speaker 1: Onboarding video definitely click-to-play rakho. Thanks everyone, Allah Hafiz.
''';
