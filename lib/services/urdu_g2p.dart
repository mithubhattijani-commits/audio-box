/// Clean-room Urdu -> Devanagari -> Kokoro-Hindi phonemes (G2P).
///
/// Pipeline (see ~/workspace/kokoro-poc/G2P-DART-SPEC.md):
///   Urdu script --(lexicon + letter/context rules)--> Devanagari
///               --(own syllable/stress/schwa rules)--> eSpeak-Hindi-like
///               phoneme string for Kokoro-82M Hindi voices (speed 0.90).
///
/// No eSpeak NG code or data is used or copied; every rule here is an
/// original Dart implementation derived from observed phoneme output.
/// Urdu spelling underdetermines short vowels, so a word lexicon is the
/// first stage and letter rules are only the fallback for unknown words.
class UrduG2p {
  UrduG2p._();

  /// Urdu script -> Devanagari (same words, script changed).
  /// Numbers/percent are expanded to words; Urdu punctuation is mapped
  /// (، -> ,, ۔ -> ।, ؟ -> ?, ؛ -> ;). Devanagari/Latin tokens pass through.
  static String toDevanagari(String urdu) {
    var text = _normaliseUrdu(urdu);
    text = _expandNumbers(text);
    text = text
        .replaceAll('،', ',')
        .replaceAll('۔', '।')
        .replaceAll('؟', '?')
        .replaceAll('؛', ';')
        .replaceAll('٪', '%');

    final parts = RegExp(r'\S+|\s+')
        .allMatches(text)
        .map((m) => m.group(0)!)
        .toList();
    final out = StringBuffer();
    var i = 0;
    var sentenceStart = true;
    while (i < parts.length) {
      final part = parts[i];
      if (part.trim().isEmpty) {
        out.write(part);
        i++;
        continue;
      }
      final (lead, core, trail) = _splitPunct(part);
      // Two-word phrases (izafat, pronouns, verb compounds, ٹی وی ...).
      if (trail.isEmpty &&
          i + 2 < parts.length &&
          parts[i + 1].trim().isEmpty) {
        final (_, core2, trail2) = _splitPunct(parts[i + 2]);
        final phrase = _phraseLexicon['$core $core2'];
        if (phrase != null) {
          out.write('$lead$phrase$trail2');
          sentenceStart = _endsSentence(trail2);
          i += 3;
          continue;
        }
        // Verb + گا/گی/گے joins into one Devanagari word (رہے گا -> रहेगा),
        // as does verb-stem + کر (دیکھ کر -> देखकर).
        final joinsFuture =
            _futureAux.contains(core2) &&
            (core.endsWith('ے') ||
                core == 'ہو' ||
                core == 'جائے' ||
                core == 'آئے');
        final joinsKar = core2 == 'کر' && _karStems.contains(core);
        if (joinsFuture || joinsKar) {
          out.write(
            '$lead${_wordToDevanagari(core)}${_wordToDevanagari(core2)}$trail2',
          );
          sentenceStart = _endsSentence(trail2);
          i += 3;
          continue;
        }
      }
      // Homographs decided by position/context: کیا = क्या at sentence
      // start, किया elsewhere; سو = सो before رہا/گیا type verbs, सौ else.
      String? dev;
      if (core == 'کیا' && !sentenceStart) dev = 'किया';
      if (core == 'سو' && i + 2 < parts.length) {
        final nextCore = _splitPunct(parts[i + 2]).$2;
        if (const {'رہا', 'رہی', 'رہے', 'گیا', 'گئی'}.contains(nextCore)) {
          dev = 'सो';
        }
      }
      out.write('$lead${dev ?? _wordToDevanagari(core)}$trail');
      sentenceStart = _endsSentence(trail);
      i++;
    }
    return out.toString().trim();
  }

  /// Urdu script -> Kokoro phoneme string.
  /// Punctuation , ? ! ; : . is preserved attached to the preceding word;
  /// the danda । (from ۔) is dropped, matching the reference pipeline.
  static String phonemes(String urdu) =>
      _devanagariToPhonemes(toDevanagari(urdu));

  /// Sentence chunks of phonemes, each at most 200 phoneme characters,
  /// split at sentence boundaries (then at word boundaries if a single
  /// sentence is still too long; never mid-word unless one word alone
  /// exceeds the limit). Sentence punctuation is preserved: ? and ! stay,
  /// and a sentence ended by ۔/. gets a final '.' pause token.
  static List<String> phonemeChunks(String urdu) {
    final sentences = <(String, String)>[]; // (text, terminator)
    final buf = StringBuffer();
    for (final rune in urdu.runes) {
      final ch = String.fromCharCode(rune);
      if (ch == '۔' || ch == '.' || ch == '؟' || ch == '?' || ch == '!') {
        sentences.add((buf.toString(), ch));
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    if (buf.toString().trim().isNotEmpty) sentences.add((buf.toString(), ''));

    final chunks = <String>[];
    for (final (sentence, terminator) in sentences) {
      var ph = phonemes(sentence).trim();
      if (ph.isEmpty) continue;
      if (terminator == '؟' || terminator == '?') {
        ph = '$ph?';
      } else if (terminator == '!') {
        ph = '$ph!';
      } else if (terminator.isNotEmpty && !ph.endsWith('.')) {
        ph = '$ph.';
      }
      // Split over-long sentences at word boundaries.
      var current = '';
      for (final word in ph.split(' ')) {
        if (word.isEmpty) continue;
        if (current.isEmpty) {
          current = word;
        } else if ('$current $word'.runes.length <= 200) {
          current = '$current $word';
        } else {
          chunks.add(current);
          current = word;
        }
        while (current.runes.length > 200) {
          final runes = current.runes.toList();
          chunks.add(String.fromCharCodes(runes.take(200)));
          current = String.fromCharCodes(runes.skip(200));
        }
      }
      if (current.isNotEmpty) chunks.add(current);
    }
    return chunks;
  }

  // ---------------------------------------------------------------------
  // Stage 1a: normalisation + numbers
  // ---------------------------------------------------------------------

  static String _normaliseUrdu(String text) {
    return text
        .replaceAll('ي', 'ی') // Arabic yeh -> Urdu yeh
        .replaceAll('ك', 'ک') // Arabic kaf -> Urdu kaf
        .replaceAll('ه', 'ہ') // Arabic heh -> gol he
        .replaceAll('ة', 'ہ')
        .replaceAll('ى', 'ی')
        .replaceAll('ـ', '') // tatweel
        .replaceAll('‌', '') // ZWNJ
        .replaceAll('‍', ''); // ZWJ
  }

  static const _digitValues = <String, int>{
    '0': 0,
    '1': 1,
    '2': 2,
    '3': 3,
    '4': 4,
    '5': 5,
    '6': 6,
    '7': 7,
    '8': 8,
    '9': 9,
    '۰': 0,
    '۱': 1,
    '۲': 2,
    '۳': 3,
    '۴': 4,
    '۵': 5,
    '۶': 6,
    '۷': 7,
    '۸': 8,
    '۹': 9,
    '٠': 0,
    '١': 1,
    '٢': 2,
    '٣': 3,
    '٤': 4,
    '٥': 5,
    '٦': 6,
    '٧': 7,
    '٨': 8,
    '٩': 9,
  };

  static int? _parseDigits(String s) {
    var value = 0;
    for (final ch in s.split('')) {
      final d = _digitValues[ch];
      if (d == null) return null;
      value = value * 10 + d;
    }
    return value;
  }

  /// Devanagari words for 0..99 (Urdu/Hindi numerals are irregular: table).
  static const _numWords = <String>[
    'सिफ़र',
    'एक',
    'दो',
    'तीन',
    'चार',
    'पाँच',
    'छह',
    'सात',
    'आठ',
    'नौ',
    'दस',
    'ग्यारह',
    'बारह',
    'तेरह',
    'चौदह',
    'पंद्रह',
    'सोलह',
    'सत्रह',
    'अठारह',
    'उन्नीस',
    'बीस',
    'इक्कीस',
    'बाईस',
    'तेईस',
    'चौबीस',
    'पच्चीस',
    'छब्बीस',
    'सत्ताईस',
    'अट्ठाईस',
    'उनतीस',
    'तीस',
    'इकतीस',
    'बत्तीस',
    'तैंतीस',
    'चौंतीस',
    'पैंतीस',
    'छत्तीस',
    'सैंतीस',
    'अड़तीस',
    'उनतालीस',
    'चालीस',
    'इकतालीस',
    'बयालीस',
    'तैंतालीस',
    'चौवालीस',
    'पैंतालीस',
    'छियालीस',
    'सैंतालीस',
    'अड़तालीस',
    'उनचास',
    'पचास',
    'इक्यावन',
    'बावन',
    'तिरपन',
    'चौवन',
    'पचपन',
    'छप्पन',
    'सत्तावन',
    'अट्ठावन',
    'उनसठ',
    'साठ',
    'इकसठ',
    'बासठ',
    'तिरेसठ',
    'चौंसठ',
    'पैंसठ',
    'छियासठ',
    'सड़सठ',
    'अड़सठ',
    'उनहत्तर',
    'सत्तर',
    'इकहत्तर',
    'बहत्तर',
    'तिहत्तर',
    'चौहत्तर',
    'पचहत्तर',
    'छिहत्तर',
    'सतहत्तर',
    'अठहत्तर',
    'उनासी',
    'अस्सी',
    'इक्यासी',
    'बयासी',
    'तिरासी',
    'चौरासी',
    'पचासी',
    'छियासी',
    'सत्तासी',
    'अट्ठासी',
    'नवासी',
    'नब्बे',
    'इक्यानवे',
    'बानवे',
    'तिरानवे',
    'चौरानवे',
    'पचानवे',
    'छियानवे',
    'सत्तानवे',
    'अट्ठानवे',
    'निन्यानवे',
  ];

  static String _numberToWords(int n) {
    if (n < 100) return _numWords[n];
    final parts = <String>[];
    var rest = n;
    for (final (scale, name) in [
      (10000000, 'करोड़'),
      (100000, 'लाख'),
      (1000, 'हज़ार'),
    ]) {
      if (rest >= scale) {
        parts.add('${_numberToWords(rest ~/ scale)} $name');
        rest %= scale;
      }
    }
    if (rest >= 100) {
      final hundreds = rest ~/ 100;
      parts.add(
        hundreds == 1 && rest == 100 ? 'सौ' : '${_numWords[hundreds]} सौ',
      );
      rest %= 100;
    }
    if (rest > 0) parts.add(_numWords[rest]);
    return parts.join(' ');
  }

  static String _expandNumbers(String text) {
    const digitClass = r'[0-9۰-۹٠-٩]';
    var result = text;
    // Percent: 50% / ۵۰٪ / ٪۵۰ -> पचास फ़ीसद
    result = result.replaceAllMapped(
      RegExp('($digitClass+)(?:\\s*[%٪])|(?:[%٪]\\s*)($digitClass+)'),
      (m) {
        final n = _parseDigits(m.group(1) ?? m.group(2)!);
        return n == null ? m.group(0)! : '${_numberToWords(n)} फ़ीसद';
      },
    );
    // Decimal: 3.5 -> तीन अशारिया पाँच (fraction digits read one by one)
    result = result.replaceAllMapped(
      RegExp('($digitClass+)\\.($digitClass+)'),
      (m) {
        final whole = _parseDigits(m.group(1)!);
        if (whole == null) return m.group(0)!;
        final frac = m
            .group(2)!
            .split('')
            .map((d) => _numWords[_digitValues[d]!])
            .join(' ');
        return '${_numberToWords(whole)} अशारिया $frac';
      },
    );
    // Plain integers (years read the same way: 2026 -> दो हज़ार छब्बीस)
    result = result.replaceAllMapped(RegExp('$digitClass+'), (m) {
      final n = _parseDigits(m.group(0)!);
      return n == null ? m.group(0)! : _numberToWords(n);
    });
    return result;
  }

  static bool _endsSentence(String trail) =>
      trail.contains('।') ||
      trail.contains('?') ||
      trail.contains('!') ||
      trail.contains('.');

  static (String, String, String) _splitPunct(String token) {
    const leadChars = '([{"\'«';
    const trailChars = ',।?!;:.)]}"\'»';
    var start = 0;
    var end = token.length;
    while (start < end && leadChars.contains(token[start])) {
      start++;
    }
    while (end > start && trailChars.contains(token[end - 1])) {
      end--;
    }
    return (
      token.substring(0, start),
      token.substring(start, end),
      token.substring(end),
    );
  }

  // ---------------------------------------------------------------------
  // Stage 1b: exception lexicon (Urdu word -> Devanagari)
  //
  // Urdu spelling does not write short vowels, so known words must come
  // from here; grow this map from real news vocabulary when a word
  // mispronounces instead of adding rules.
  // ---------------------------------------------------------------------

  static const _futureAux = {'گا', 'گی', 'گے'};
  static const _karStems = {
    'دیکھ',
    'پڑھ',
    'سن',
    'بول',
    'کھا',
    'پی',
    'جا',
    'آ',
    'لے',
    'دے',
    'سوچ',
    'سمجھ',
  };

  static const _phraseLexicon = <String, String>{
    'السلام علیکم': 'अस्सलामु अलैकुम',
    'ٹی وی': 'टीवी',
    'محکمہ موسمیات': 'महकम-ए-मौसमियात',
    'درجہ حرارت': 'दर्जा-ए-हरारत',
    'ژالہ باری': 'ज़ाला-बारी',
    'خوش آمدید': 'ख़ुश आमदीद',
    'خدا حافظ': 'ख़ुदा हाफ़िज़',
    'میں نے': 'मैंने',
    'اس نے': 'उसने',
    'کس نے': 'किसने',
    'جس نے': 'जिसने',
    'ہم نے': 'हमने',
    'تم نے': 'तुमने',
    'انہوں نے': 'उन्होंने',
    'ان کا': 'उनका',
    'ان کی': 'उनकी',
    'ان کے': 'उनके',
    'اس کا': 'इसका',
    'اس کی': 'इसकी',
    'اس کے': 'इसके',
    'کس کا': 'किसका',
    'جس کا': 'जिसका',
    'جس سے': 'जिससे',
    'اس سے': 'इससे',
    'کس سے': 'किससे',
    'اس لیے': 'इसलिए',
    'کر کے': 'करके',
    'وزیر اعظم': 'वज़ीर-ए-आज़म',
    'اسلام آباد': 'इस्लामाबाद',
    'خیبر پختونخوا': 'ख़ैबर पख़्तूनख़्वा',
    'بات چیت': 'बातचीत',
    'برائے مہربانی': 'बराए मेहरबानी',
    'طالب علم': 'तालिब-ए-इल्म',
    'فی الحال': 'फ़िलहाल',
  };

  static const _lexicon = <String, String>{
    // Greetings / function words / pronouns
    'السلام': 'अस्सलामु', 'علیکم': 'अलैकुम', 'شکریہ': 'शुक्रिया',
    'خدا': 'ख़ुदा', 'حافظ': 'हाफ़िज़', 'اللہ': 'अल्लाह', 'محمد': 'मुहम्मद',
    'رسول': 'रसूल', 'انشاءاللہ': 'इंशाअल्लाह', 'ماشاءاللہ': 'माशाअल्लाह',
    'یہ': 'ये', 'وہ': 'वो', 'ہے': 'है', 'ہیں': 'हैं', 'میں': 'में',
    'نہیں': 'नहीं', 'کہ': 'कि', 'کی': 'की', 'کا': 'का', 'کے': 'के',
    'کو': 'को', 'سے': 'से', 'اور': 'और', 'نے': 'ने', 'پر': 'पर',
    'بھی': 'भी', 'لیکن': 'लेकिन', 'مگر': 'मगर', 'یا': 'या', 'تو': 'तो',
    'جو': 'जो', 'کیا': 'क्या', 'کیوں': 'क्यों', 'کیسے': 'कैसे',
    'کہاں': 'कहाँ', 'کون': 'कौन', 'کتنا': 'कितना', 'کوئی': 'कोई',
    'کچھ': 'कुछ', 'سب': 'सब', 'ہر': 'हर', 'تمام': 'तमाम',
    'اس': 'इस', 'ان': 'उन', 'ہم': 'हम', 'تم': 'तुम', 'آپ': 'आप',
    'میرا': 'मेरा', 'تیرا': 'तेरा', 'ہمارا': 'हमारा', 'تمہارا': 'तुम्हारा',
    'ابھی': 'अभी', 'پھر': 'फिर', 'ہمیشہ': 'हमेशा', 'کبھی': 'कभी',
    'ہاں': 'हाँ', 'جی': 'जी', 'مہربانی': 'मेहरबानी',
    'تھا': 'था', 'تھی': 'थी', 'تھے': 'थे', 'ہو': 'हो', 'ہوں': 'हूँ',
    'ہوگا': 'होगा', 'ہوگی': 'होगी', 'رہا': 'रहा', 'رہی': 'रही', 'رہے': 'रहे',
    'رہیے': 'रहिए', 'چاہیے': 'चाहिए', 'چاہتا': 'चाहता', 'چاہتی': 'चाहती',
    'سکتا': 'सकता', 'سکتی': 'सकती', 'گا': 'गा', 'گی': 'गी', 'گے': 'गे',
    'جبکہ': 'जब्कि', 'کیونکہ': 'क्योंकि', 'اگر': 'अगर', 'جب': 'जब',
    'تب': 'तब', 'اب': 'अब', 'بہت': 'बहुत', 'تھوڑا': 'थोड़ा',
    'زیادہ': 'ज़्यादा', 'کم': 'कम', 'جلدی': 'जल्दी', 'دیر': 'देर',
    // News core vocabulary (spec seed)
    'نگران': 'निग्रान', 'جانی': 'जानी', 'خوش': 'ख़ुश', 'آمدید': 'आमदीद',
    'اہم': 'अहम', 'خبر': 'ख़बर', 'خبریں': 'ख़बरें', 'خبروں': 'ख़बरों',
    'شامل': 'शामिल', 'موسم': 'मौसम', 'خوشگوار': 'ख़ुशगवार',
    'عوام': 'अवाम', 'ریلیف': 'रिलीफ़', 'اقدامات': 'इक़दामात',
    'اعلان': 'ऐलान', 'مزید': 'मज़ीद', 'تفصیل': 'तफ़सील',
    'تفصیلات': 'तफ़सीलात', 'محکمہ': 'महकमा', 'موسمیات': 'मौसमियात',
    'درجہ': 'दर्जा', 'حرارت': 'हरारत', 'معمول': 'मामूल',
    'مطابق': 'मुताबिक़', 'مختلف': 'मुख़्तलिफ़', 'علاقہ': 'इलाक़ा',
    'علاقوں': 'इलाक़ों', 'ہلکی': 'हल्की', 'حکومت': 'हुकूमत',
    'مہنگائی': 'महंगाई', 'انتظار': 'इंतज़ार', 'استاد': 'उस्ताद',
    'عدالت': 'अदालत', 'قانون': 'क़ानून', 'فیصلہ': 'फ़ैसला',
    'غریب': 'ग़रीब', 'انصاف': 'इंसाफ़', 'بارش': 'बारिश',
    'سیلاب': 'सैलाब', 'خطرہ': 'ख़तरा', 'احتیاط': 'एहतियात',
    'مریض': 'मरीज़', 'ضرورت': 'ज़रूरत', 'آرام': 'आराम', 'دوا': 'दवा',
    'شہر': 'शहर', 'وزیر': 'वज़ीर', 'صدر': 'सदर', 'پولیس': 'पुलिस',
    'فوج': 'फ़ौज', 'جج': 'जज', 'وکیل': 'वकील', 'ملزم': 'मुलज़िम',
    'گرفتار': 'गिरफ़्तार', 'رہائی': 'रिहाई', 'قتل': 'क़त्ल', 'زخمی': 'ज़ख़्मी',
    'ہلاک': 'हलाक', 'حادثہ': 'हादसा', 'آگ': 'आग', 'بجلی': 'बिजली',
    'گیس': 'गैस', 'پیٹرول': 'पेट्रोल', 'قیمت': 'क़ीमत', 'مہنگا': 'महंगा',
    'سستا': 'सस्ता', 'بازار': 'बाज़ार', 'گاؤں': 'गाँव', 'ضلع': 'ज़िला',
    'صوبہ': 'सूबा', 'ملک': 'मुल्क', 'پاکستان': 'पाकिस्तान',
    'بھارت': 'भारत', 'دنیا': 'दुनिया', 'لوگ': 'लोग', 'آدمی': 'आदमी',
    'عورت': 'औरत', 'بچہ': 'बच्चा', 'بچے': 'बच्चे', 'بچوں': 'बच्चों',
    'مرد': 'मर्द', 'نوجوان': 'नौजवान', 'بزرگ': 'बुज़ुर्ग',
    'اسکول': 'स्कूल', 'کالج': 'कॉलेज', 'یونیورسٹی': 'यूनिवर्सिटी',
    'امتحان': 'इम्तिहान', 'نتیجہ': 'नतीजा', 'کھیل': 'खेल',
    'کرکٹ': 'क्रिकेट', 'فٹبال': 'फ़ुटबॉल', 'جیت': 'जीत', 'ہار': 'हार',
    'ٹیم': 'टीम', 'کھلاڑی': 'खिलाड़ी', 'دھوپ': 'धूप', 'سردی': 'सर्दी',
    'گرمی': 'गर्मी', 'ہوا': 'हवा', 'بادل': 'बादल', 'زلزلہ': 'ज़लज़ला',
    'بیماری': 'बीमारी', 'اسپتال': 'अस्पताल', 'ڈاکٹر': 'डॉक्टर',
    'علاج': 'इलाज', 'صحت': 'सेहत', 'خوراک': 'ख़ुराक', 'روٹی': 'रोटी',
    'چاول': 'चावल', 'سبزی': 'सब्ज़ी', 'پھل': 'फल', 'دودھ': 'दूध',
    'چائے': 'चाय', 'وقت': 'वक़्त', 'دن': 'दिन', 'رات': 'रात',
    'صبح': 'सुबह', 'شام': 'शाम', 'دوپہر': 'दोपहर', 'آج': 'आज',
    'کل': 'कल', 'پرسوں': 'परसों', 'اجلاس': 'इजलास', 'میٹنگ': 'मीटिंग',
    'دورہ': 'दौरा', 'ملاقات': 'मुलाक़ात', 'بات': 'बात', 'سوال': 'सवाल',
    'جواب': 'जवाब', 'مسئلہ': 'मसला', 'حل': 'हल', 'کوشش': 'कोशिश',
    'کامیابی': 'कामयाबी', 'ناکامی': 'नाकामी', 'ترقی': 'तरक़्क़ी',
    'منصوبہ': 'मनसूबा', 'پروگرام': 'प्रोग्राम', 'تقریب': 'तक़रीब',
    'مہمان': 'मेहमान', 'خصوصی': 'ख़ुसूसी', 'عام': 'आम', 'بڑا': 'बड़ा',
    'چھوٹا': 'छोटा', 'نیا': 'नया', 'نئی': 'नई', 'نئے': 'नए',
    'پرانا': 'पुराना', 'اچھا': 'अच्छा', 'برا': 'बुरा',
    'خوبصورت': 'ख़ूबसूरत', 'مشکل': 'मुश्किल', 'آسان': 'आसान',
    'ضروری': 'ज़रूरी', 'ممکن': 'मुमकिन', 'ناممکن': 'नामुमकिन',
    'دوسرا': 'दूसरा', 'پہلا': 'पहला', 'آخری': 'आख़िरी', 'اگلا': 'अगला',
    'پچھلا': 'पिछला', 'شروع': 'शुरू', 'ختم': 'ख़त्म', 'جاری': 'जारी',
    'بند': 'बंद', 'کھلا': 'खुला', 'پالیسی': 'पॉलिसी', 'کمی': 'कमी',
    'رعایت': 'रियायत', 'روپے': 'रुपए', 'فیصد': 'फ़ीसद',
    'کتاب': 'किताब', 'زندگی': 'ज़िंदगी', 'یاد': 'याद', 'بجے': 'बजे',
    'خود': 'ख़ुद', 'دور': 'दूर', 'عید': 'ईद', 'ایک': 'एक',
    'ایسا': 'ऐसा', 'علم': 'इल्म', 'عمر': 'उमर', 'معلوم': 'मालूम',
    'جمعہ': 'जुमा', 'رنگ': 'रंग', 'ژالہ': 'ज़ाला', 'غلط': 'ग़लत',
    'موبائل': 'मोबाइल', 'کمپیوٹر': 'कंप्यूटर', 'میچ': 'मैच',
    'اوور': 'ओवर', 'آدھا': 'आधा', 'ڈھائی': 'ढाई', 'سوا': 'सवा',
    'پونا': 'पौना', 'پانی': 'पानी', 'گرم': 'गर्म', 'بعد': 'बाद',
    'پورا': 'पूरा', 'گھر': 'घर', 'چھت': 'छत', 'گھور': 'घूर',
    'سو': 'सौ', 'چکے': 'चुके', 'چکا': 'चुका', 'چکی': 'चुकी',
    'بج': 'बज', 'ٹرک': 'ट्रक', 'ڈرائیور': 'ड्राइवर', 'بڑی': 'बड़ी',
    'سڑک': 'सड़क', 'گاڑی': 'गाड़ी', 'چلا': 'चला', 'پلائی': 'पिलाई',
    'گئی': 'गई', 'کھانا': 'खाना', 'لیا': 'लिया', 'دیا': 'दिया',
    'کہا': 'कहा', 'سنایا': 'सुनाया', 'ملا': 'मिला', 'بڑھ': 'बढ़',
    'لڑکا': 'लड़का', 'لڑکی': 'लड़की', 'گھڑی': 'घड़ी', 'دیکھ': 'देख',
    'پڑھنے': 'पढ़ने', 'بیٹھ': 'बैठ', 'دیکھتے': 'देखते', 'دینے': 'देने',
    'لیے': 'लिए', 'گیا': 'गया', 'آئے': 'आए',
    'چلے': 'चले', 'ملے': 'मिले', 'کرے': 'करे', 'جائے': 'जाए',
    'کر': 'कर', 'کریں': 'करें', 'کرنا': 'करना', 'دیکھا': 'देखा',
    'سنا': 'सुना', 'بولا': 'बोला', 'لکھا': 'लिखा', 'پڑھا': 'पढ़ा',
    'کھایا': 'खाया', 'پیا': 'पिया', 'آیا': 'आया', 'آئی': 'आई',
    'گئے': 'गए', 'چلی': 'चली', 'بیٹھا': 'बैठा', 'کھڑا': 'खड़ा',
    'سویا': 'सोया', 'جاگا': 'जागा', 'اٹھا': 'उठा', 'گرا': 'गिरा',
    'جا': 'जा', 'کھا': 'खा', 'پی': 'पी', 'لے': 'ले', 'دے': 'दे',
    'سن': 'सुन', 'بول': 'बोल', 'پڑھ': 'पढ़', 'سوچ': 'सोच',
    'سمجھ': 'समझ', 'صاف': 'साफ़', 'ڈگری': 'डिग्री',
    // ع-initial and other vowel-ambiguous common words
    'عزت': 'इज़्ज़त', 'عقل': 'अक़्ल', 'عمل': 'अमल',
    'عرصہ': 'अरसा', 'عجیب': 'अजीब', 'عظیم': 'अज़ीम', 'عیسائی': 'ईसाई',
    'اعتماد': 'एतमाद', 'ایمان': 'ईमान', 'شعر': 'शेर', 'دعا': 'दुआ',
    'خواب': 'ख़्वाब', 'خواہش': 'ख़्वाहिश', 'روز': 'रोज़', 'نوٹ': 'नोट',
    'دیوار': 'दीवार', 'جوان': 'जवान', 'سیاہ': 'सियाह', 'شاہ': 'शाह',
    'بہتر': 'बेहतर', 'محبت': 'मुहब्बत',
    'پیار': 'प्यार', 'تیار': 'तैयार', 'بیمار': 'बीमार',
    'اسٹیشن': 'स्टेशन', 'اسٹوڈیو': 'स्टूडियो', 'اسمارٹ': 'स्मार्ट',
    'اسکیم': 'स्कीम', 'اسکور': 'स्कोर', 'اسٹار': 'स्टार',
    'اسٹائل': 'स्टाइल', 'استقبال': 'इस्तक़बाल',
    'نماز': 'नमाज़', 'مسجد': 'मस्जिद', 'رمضان': 'रमज़ान',
    // Places
    'لاہور': 'लाहौर', 'کراچی': 'कराची', 'پشاور': 'पेशावर',
    'کوئٹہ': 'क्वेटा', 'ملتان': 'मुल्तान', 'فیصل آباد': 'फ़ैसलाबाद',
    'راولپنڈی': 'रावलपिंडी', 'شیخوپورہ': 'शेख़ूपुरा', 'ننکانہ': 'ननकाना',
    'گوجرانوالہ': 'गुजराँवाला', 'سیالکوٹ': 'सियालकोट',
    'حیدرآباد': 'हैदराबाद', 'پنجاب': 'पंजाब', 'سندھ': 'सिंध',
    'بلوچستان': 'बलोचिस्तान', 'کشمیر': 'कश्मीर', 'گلگت': 'गिलगित',
    // Months / weekdays
    'جنوری': 'जनवरी', 'فروری': 'फ़रवरी', 'مارچ': 'मार्च',
    'اپریل': 'अप्रैल', 'مئی': 'मई', 'جون': 'जून', 'جولائی': 'जुलाई',
    'اگست': 'अगस्त', 'ستمبر': 'सितंबर', 'اکتوبر': 'अक्टूबर',
    'نومبر': 'नवंबर', 'دسمبر': 'दिसंबर', 'سوموار': 'सोमवार',
    'منگل': 'मंगल', 'بدھ': 'बुध', 'جمعرات': 'जुमेरात',
    'ہفتہ': 'हफ़्ता', 'اتوار': 'इतवार',
    // Spelled-out numbers
    'صفر': 'सिफ़र', 'دو': 'दो', 'تین': 'तीन', 'چار': 'चार',
    'پانچ': 'पाँच', 'چھ': 'छह', 'سات': 'सात', 'آٹھ': 'आठ',
    'نو': 'नौ', 'دس': 'दस', 'گیارہ': 'ग्यारह', 'بارہ': 'बारह',
    'تیرہ': 'तेरह', 'چودہ': 'चौदह', 'پندرہ': 'पंद्रह', 'سولہ': 'सोलह',
    'سترہ': 'सत्रह', 'اٹھارہ': 'अठारह', 'انیس': 'उन्नीस', 'بیس': 'बीस',
    'اکیس': 'इक्कीस', 'بائیس': 'बाईस', 'تئیس': 'तेईस', 'چوبیس': 'चौबीस',
    'پچیس': 'पच्चीस', 'چھبیس': 'छब्बीस', 'ستائیس': 'सत्ताईस',
    'اٹھائیس': 'अट्ठाईस', 'انتیس': 'उनतीस', 'تیس': 'तीस',
    'چالیس': 'चालीस', 'پچاس': 'पचास', 'ساٹھ': 'साठ', 'ستر': 'सत्तर',
    'اسی': 'अस्सी', 'نوے': 'नब्बे', 'ہزار': 'हज़ार', 'لاکھ': 'लाख',
    'کروڑ': 'करोड़', 'ارب': 'अरब', 'تیسرا': 'तीसरा', 'چوتھا': 'चौथा',
    'ہندی': 'हिंदी', 'پنجا': 'पंजा', 'چاند': 'चाँद', 'ماں': 'माँ',
    'آنکھ': 'आँख', 'منہ': 'मुँह', 'طور': 'तौर', 'نامعلوم': 'नामालूम',
    'لفظ': 'लफ़्ज़',
  };

  // ---------------------------------------------------------------------
  // Stage 1c: unknown-word letter/context transliteration
  // ---------------------------------------------------------------------

  static final _diacriticRe = RegExp(
    '[\u064B-\u0654\u0670]',
  ); // tanwin..hamza, superscript alef
  static String _stripDiacritics(String w) => w.replaceAll(_diacriticRe, '');

  static String _wordToDevanagari(String core) {
    if (core.isEmpty) return core;
    // Already Devanagari or Latin: pass through unchanged.
    if (RegExp(r'^[ऀ-ॿA-Za-z0-9]').hasMatch(core)) return core;
    final plain = _stripDiacritics(core);
    final hit = _lexicon[core] ?? _lexicon[plain];
    if (hit != null) return hit;
    // Oblique-plural suffixes on a known stem: خبروں، کتابیں، لڑکیاں
    for (final (suffix, devSuffix) in [
      ('یاں', 'ियाँ'),
      ('وں', 'ों'),
      ('یں', 'ें'),
    ]) {
      if (plain.endsWith(suffix) && plain.length > suffix.length) {
        final stem = plain.substring(0, plain.length - suffix.length);
        var stemDev = _lexicon[stem] ?? _transliterate(stem);
        if (suffix == 'یاں' && stemDev.endsWith('ी')) {
          stemDev = stemDev.substring(0, stemDev.length - 1);
          return '$stemDev$devSuffix';
        }
        if (stemDev.endsWith('ा')) {
          stemDev = stemDev.substring(0, stemDev.length - 1);
        }
        return '$stemDev$devSuffix';
      }
    }
    return _transliterate(core);
  }

  static const _consonants = <String, String>{
    'ب': 'ब',
    'پ': 'प',
    'ت': 'त',
    'ٹ': 'ट',
    'ث': 'स',
    'ج': 'ज',
    'چ': 'च',
    'ح': 'ह',
    'خ': 'ख़',
    'د': 'द',
    'ڈ': 'ड',
    'ذ': 'ज़',
    'ر': 'र',
    'ڑ': 'ड़',
    'ز': 'ज़',
    'ژ': 'ज़',
    'س': 'स',
    'ش': 'श',
    'ص': 'स',
    'ض': 'ज़',
    'ط': 'त',
    'ظ': 'ज़',
    'غ': 'ग़',
    'ف': 'फ़',
    'ق': 'क़',
    'ک': 'क',
    'گ': 'ग',
    'ل': 'ल',
    'م': 'म',
    'ن': 'न',
  };

  /// Consonant + do-chashmi he (ھ) aspirated forms. پھ = फ (pʰ), not फ़.
  static const _aspirates = <String, String>{
    'ب': 'भ',
    'پ': 'फ',
    'ت': 'थ',
    'ٹ': 'ठ',
    'ج': 'झ',
    'چ': 'छ',
    'د': 'ध',
    'ڈ': 'ढ',
    'ک': 'ख',
    'گ': 'घ',
    'ڑ': 'ढ़',
  };

  /// Letter rules for words missing from the lexicon. Short vowels are
  /// unwritten in Urdu, so this can only give the inherent-vowel reading;
  /// stage 2 schwa deletion then removes what it can.
  static String _transliterate(String word) {
    // Split into letters with their diacritics attached.
    final letters = <String>[];
    final marks = <String>[];
    for (final ch in word.split('')) {
      if (_diacriticRe.hasMatch(ch) && letters.isNotEmpty) {
        marks[marks.length - 1] += ch;
      } else {
        letters.add(ch);
        marks.add('');
      }
    }
    final out = StringBuffer();
    var canMatra = false; // last unit is a consonant awaiting a vowel sign
    var i = 0;
    void matra(String sign, String independent) {
      out.write(canMatra ? sign : independent);
      canMatra = false;
    }

    while (i < letters.length) {
      final ch = letters[i];
      final mark = marks[i];
      final next = i + 1 < letters.length ? letters[i + 1] : '';
      final isLast = i == letters.length - 1;
      if (_consonants.containsKey(ch)) {
        var dev = _consonants[ch]!;
        if (next == 'ھ' && _aspirates.containsKey(ch)) {
          dev = _aspirates[ch]!;
          i++; // consume ھ
        }
        out.write(dev);
        canMatra = true;
        if (mark.contains('ّ')) {
          // shadda: geminate (بچّہ -> बच्चा)
          out.write('्$dev');
        }
        if (mark.contains('ْ')) {
          out.write('्'); // jazm/sukun
          canMatra = false;
        } else if (mark.contains('ِ')) {
          out.write('ि'); // zer
          canMatra = false;
        } else if (mark.contains('ُ')) {
          out.write('ु'); // pesh
          canMatra = false;
        }
        // zabar = inherent vowel: nothing to write.
      } else if (ch == 'ا') {
        if (i == 0 && next == 'و') {
          out.write('ओ'); // او initial default (اور/اوور are lexical)
          i++;
          canMatra = false;
        } else if (i == 0 && next == 'ی') {
          out.write('ए'); // ای initial default (ایک/ایسا are lexical)
          i++;
          canMatra = false;
        } else if (i == 0) {
          out.write(
            mark.contains('ِ')
                ? 'इ'
                : mark.contains('ُ')
                ? 'उ'
                : 'अ',
          );
          canMatra = false;
        } else {
          matra('ा', 'आ');
        }
      } else if (ch == 'آ') {
        if (i == 0) {
          out.write('आ');
          canMatra = false;
        } else {
          matra('ा', 'आ');
        }
      } else if (ch == 'و') {
        if (i == 0 || !canMatra || next == 'ا') {
          out.write('व'); // consonant و (وقت، ہوا type)
          canMatra = true;
        } else {
          matra('ो', 'ओ'); // default vowel و (دو، روز type; دور/خوش lexical)
        }
      } else if (ch == 'ی') {
        if (i == 0) {
          out.write('य');
          canMatra = true;
        } else if (canMatra && next == 'ا') {
          out.write('िया'); // کیا/دیا type (گیا/پیار lexical)
          i++;
          canMatra = false;
        } else {
          matra('ी', 'ई');
        }
      } else if (ch == 'ے') {
        matra('े', 'ए');
      } else if (ch == 'ہ') {
        if (isLast && canMatra && i > 0) {
          out.write('ा'); // final gol he (محکمہ، درجہ type)
          canMatra = false;
        } else {
          out.write('ह');
          canMatra = true;
        }
      } else if (ch == 'ھ') {
        out.write('ह');
        canMatra = true;
      } else if (ch == 'ع') {
        if (i == 0) {
          out.write('अ'); // vowel carrier (علم/عید/اعلان lexical)
          canMatra = false;
        }
        // medial/final ع is silent (معمول/بعد lexical)
      } else if (ch == 'ئ') {
        matra('ी', 'ई'); // hamza glide (نئی/گئی lexical)
      } else if (ch == 'ؤ') {
        matra('ो', 'ओ');
      } else if (ch == 'ء') {
        // hamza: glide only, no separate sound (نئے/چائے lexical)
      } else if (ch == 'ں') {
        out.write('ं'); // noon ghunna: nasalise previous vowel
        canMatra = false;
      } else if (ch == '-') {
        out.write('-');
        canMatra = false;
      }
      // Unknown letters are dropped rather than passed to stage 2.
      i++;
    }
    return out.toString();
  }

  // ---------------------------------------------------------------------
  // Stage 2: Devanagari -> Kokoro phonemes (own rules, eSpeak-Hindi-like)
  // ---------------------------------------------------------------------

  /// Exact phonemes for irregular/frequent words where the general
  /// stress/schwa heuristic is known to differ from the reference output.
  static const _phonemeOverrides = <String, String>{
    'अहम': 'ˈɛhəm',
    'सामान्य': 'saːmˈaːnjə',
    'संत': 'sˈʌnt',
    'महकमा': 'mˈʌhəkmaː',
    'नमस्कार': 'nˌəmskˈaːɾ',
    'एहतियात': 'ˌeːhətɪjˈaːt',
    'ज़िंदगी': 'zˈĩdɡˌi',
    'दिसंबर': 'dɪsˈʌmbəɾ',
    'सितंबर': 'sɪtˈʌmbəɾ',
    'उनका': 'ˌʊnkˌaː',
    'जिससे': 'ɟˈɪssˌeː',
    'पढ़ने': 'pˈʌr.hənˌeː',
    'पढ़ना': 'pˈʌr.hənˌaː',
    'मुहम्मद': 'mʊhˈʌmməd',
    'लड़कियाँ': 'lˈʌr.kˌɪjã',
    'क': 'kˈə',
    'गर्म': 'ɡˈʌrm',
    'महकम-ए-मौसमियात': 'mˈʌhəkˌəmˈeːmˌɔːsmɪjˈaːt',
  };

  /// Function words carrying no stress mark.
  static const _unstressed = {
    'ये',
    'की',
    'का',
    'के',
    'को',
    'में',
    'से',
    'और',
    'है',
    'हैं',
    'था',
    'थी',
    'क्या',
    'वो',
    'हो',
  };

  /// Words carrying secondary stress only.
  static const _secondaryOnly = {'तुम', 'आप', 'रहा', 'रहे', 'रही'};

  static String _devanagariToPhonemes(String dev) {
    final out = <String>[];
    for (final token in dev.split(RegExp(r'\s+'))) {
      if (token.isEmpty) continue;
      final (lead, core, trail) = _splitPunct(token);
      if (core.isEmpty) continue;
      // Keep only Kokoro-vocab punctuation, attached to the word; । drops.
      final punct = trail.split('').where((c) => ',.?!;:'.contains(c)).join();
      out.add('${_wordPhonemes(core)}$punct');
      // ignore: unused_local_variable
      final _ = lead;
    }
    return out.join(' ');
  }

  static String _wordPhonemes(String core) {
    final override = _phonemeOverrides[core];
    if (override != null) return override;
    if (core.contains('-')) {
      // Hyphen joins without space/pause (दर्जा-ए-हरारत, ज़ाला-बारी).
      return core
          .split('-')
          .where((p) => p.isNotEmpty)
          .map(_wordPhonemes)
          .join();
    }
    if (RegExp(r'^[A-Za-z0-9]+$').hasMatch(core)) return core.toLowerCase();
    final syllables = _parseSyllables(core);
    if (syllables.isEmpty) return '';
    _deleteSchwas(syllables);
    final (primary, secondary) = _stress(core, syllables);
    return _emit(core, syllables, primary, secondary);
  }

  static const _devConsonants = <int, String>{
    0x0915: 'k',
    0x0916: 'kʰ',
    0x0917: 'ɡ',
    0x0918: 'ɡʰ',
    0x0919: 'ŋ',
    0x091A: 'c',
    0x091B: 'cʰ',
    0x091C: 'ɟ',
    0x091D: 'ɟʰ',
    0x091E: 'ɲ',
    0x091F: 'ʈ',
    0x0920: 'ʈʰ',
    0x0921: 'ɖ',
    0x0922: 'ɖʰ',
    0x0923: 'ɳ',
    0x0924: 't',
    0x0925: 'tʰ',
    0x0926: 'd',
    0x0927: 'dʰ',
    0x0928: 'n',
    0x092A: 'p',
    0x092B: 'pʰ',
    0x092C: 'b',
    0x092D: 'bʰ',
    0x092E: 'm',
    0x092F: 'j',
    0x0930: 'ɾ',
    0x0932: 'l',
    0x0935: 'ʋ',
    0x0936: 'ʃ',
    0x0937: 'ʂ',
    0x0938: 's',
    0x0939: 'h',
    0x0933: 'ɭ',
  };

  /// Base consonant rune + nukta -> phoneme (क़ ख़ ग़ ज़ फ़ ड़ ढ़).
  static const _nuktaPhonemes = <int, String>{
    0x0915: 'q',
    0x0916: 'x',
    0x0917: 'ɣ',
    0x091C: 'z',
    0x092B: 'f',
    0x0921: 'r.',
    0x0922: 'r.h',
    0x092F: 'j',
    0x0928: 'n',
    0x0930: 'ɾ',
  };

  /// Precomposed nukta letters -> base consonant rune.
  static const _precomposedNukta = <int, int>{
    0x0958: 0x0915,
    0x0959: 0x0916,
    0x095A: 0x0917,
    0x095B: 0x091C,
    0x095C: 0x0921,
    0x095D: 0x0922,
    0x095E: 0x092B,
    0x095F: 0x092F,
  };

  static const _matras = <int, String>{
    0x093E: 'aː',
    0x093F: 'ɪ',
    0x0940: 'iː',
    0x0941: 'ʊ',
    0x0942: 'uː',
    0x0943: 'ɾɪ',
    0x0947: 'eː',
    0x0948: 'ɛː',
    0x094B: 'oː',
    0x094C: 'ɔː',
    0x0949: 'ɔ',
    0x0945: 'ɛ',
    0x0946: 'ɛ',
    0x094A: 'ɔ',
  };

  static const _independentVowels = <int, String>{
    0x0905: 'ə',
    0x0906: 'aː',
    0x0907: 'ɪ',
    0x0908: 'iː',
    0x0909: 'ʊ',
    0x090A: 'uː',
    0x090B: 'ɾɪ',
    0x090F: 'eː',
    0x0910: 'ɛː',
    0x0913: 'oː',
    0x0914: 'ɔː',
    0x0911: 'ɔ',
    0x090D: 'ɛ',
  };

  static List<_Syl> _parseSyllables(String word) {
    final runes = word.runes.toList();
    final syllables = <_Syl>[];
    var i = 0;
    int? nasalAt(int idx) =>
        idx < runes.length && (runes[idx] == 0x0902 || runes[idx] == 0x0901)
        ? (runes[idx] == 0x0902 ? 1 : 2)
        : null;

    while (i < runes.length) {
      final r = runes[i];
      if (_independentVowels.containsKey(r)) {
        final syl = _Syl([], _independentVowels[r]!, inherent: r == 0x0905);
        syl.initialA = r == 0x0905 && syllables.isEmpty;
        i++;
        final nasal = nasalAt(i);
        if (nasal != null) {
          syl.nasal = nasal;
          i++;
        }
        syllables.add(syl);
      } else if (_devConsonants.containsKey(r) ||
          _precomposedNukta.containsKey(r)) {
        // Collect a consonant cluster: C (halant C)*
        final onset = <String>[];
        var codaOnly = false;
        while (true) {
          final base = _precomposedNukta[runes[i]] ?? runes[i];
          var phoneme = _precomposedNukta.containsKey(runes[i])
              ? _nuktaPhonemes[base]!
              : _devConsonants[base]!;
          i++;
          if (i < runes.length && runes[i] == 0x093C) {
            phoneme = _nuktaPhonemes[base] ?? phoneme; // nukta sign
            i++;
          }
          onset.add(phoneme);
          if (i < runes.length && runes[i] == 0x094D) {
            i++; // halant
            if (i < runes.length &&
                (_devConsonants.containsKey(runes[i]) ||
                    _precomposedNukta.containsKey(runes[i]))) {
              continue; // cluster continues
            }
            codaOnly = true; // word-final halant consonant(s)
          }
          break;
        }
        if (codaOnly) {
          if (syllables.isNotEmpty) {
            syllables.last.coda.addAll(onset);
          } else {
            syllables.add(_Syl(onset, '', inherent: false)..deleted = true);
          }
          continue;
        }
        // ज्ञ -> ɡj (क्ष -> kʃ and त्र -> tɾ fall out of the table).
        if (onset.length == 2 && onset[0] == 'ɟ' && onset[1] == 'ɲ') {
          onset[0] = 'ɡ';
          onset[1] = 'j';
        }
        var vowel = 'ə';
        var inherent = true;
        if (i < runes.length && _matras.containsKey(runes[i])) {
          vowel = _matras[runes[i]]!;
          inherent = false;
          i++;
        }
        final syl = _Syl(onset, vowel, inherent: inherent);
        final nasal = nasalAt(i);
        if (nasal != null) {
          syl.nasal = nasal;
          i++;
        }
        if (i < runes.length && runes[i] == 0x0903) {
          syl.coda.add('h'); // visarga
          i++;
        }
        syllables.add(syl);
      } else if (r == 0x0902 || r == 0x0901) {
        if (syllables.isNotEmpty) syllables.last.nasal = r == 0x0902 ? 1 : 2;
        i++;
      } else {
        i++; // unknown Devanagari sign: skip, never emit to Kokoro
      }
    }
    return syllables;
  }

  static void _deleteSchwas(List<_Syl> syllables) {
    if (syllables.length <= 1) return;
    final last = syllables.last;
    // Word-final inherent schwa deletes, except after a final glide/nasal
    // cluster (प्रश्न, सामान्य, शून्य keep; गर्म, कर्म delete).
    final keepFinalCluster =
        last.onset.length >= 2 &&
        (last.onset.last == 'j' || last.onset.last == 'n');
    if (last.inherent && !keepFinalCluster) {
      last.deleted = true;
    }
    // Medial: delete VCəCV when the next vowel is a full (non-inherent)
    // vowel and the resulting cluster stays within two consonants
    // (सरकार, महकमा, लड़का delete; ख़ुशगवार, मुख़्तलिफ़, कमल keep).
    for (var i = syllables.length - 2; i >= 1; i--) {
      final syl = syllables[i];
      final next = syllables[i + 1];
      if (syl.inherent &&
          syl.nasal == 0 &&
          !next.inherent &&
          !next.deleted &&
          syl.onset.length + next.onset.length <= 2) {
        syl.deleted = true;
      }
    }
  }

  static const _longVowels = {'aː', 'iː', 'uː', 'eː', 'ɛː', 'oː', 'ɔː'};

  /// Returns (primary, secondary) syllable indices, -1 for none.
  /// Heuristic approximation of the reference stress: primary on the
  /// rightmost heavy syllable (a final open long vowel does not count),
  /// else the first syllable; secondary on the first syllable when the
  /// primary is late, or on the final syllable in the documented
  /// primary-first patterns (लड़का, देखते, मुख़्तलिफ़ type).
  static (int, int) _stress(String word, List<_Syl> syllables) {
    final effective = [
      for (var i = 0; i < syllables.length; i++)
        if (!syllables[i].deleted) i,
    ];
    if (effective.isEmpty) return (-1, -1);
    if (_unstressed.contains(word)) return (-1, -1);
    if (_secondaryOnly.contains(word)) return (-1, effective.first);
    if (effective.length == 1) return (effective.first, -1);

    var primary = effective.first;
    for (final idx in effective) {
      final syl = syllables[idx];
      final isFinalOpen =
          idx == effective.last &&
          syl.coda.isEmpty &&
          idx == syllables.length - 1;
      if (_longVowels.contains(syl.vowel) && !isFinalOpen) primary = idx;
    }

    var secondary = -1;
    final primaryPos = effective.indexOf(primary);
    if (primaryPos >= 2) {
      secondary = effective.first;
    } else if (primaryPos == 1) {
      final first = syllables[effective.first];
      final deletedBetween = syllables
          .sublist(effective.first + 1, primary)
          .any((s) => s.deleted);
      final firstClosedHeavy =
          (_longVowels.contains(first.vowel) || first.nasal != 0) &&
          syllables[primary].onset.length >= 2;
      if (deletedBetween || firstClosedHeavy) secondary = effective.first;
    } else {
      // Primary on first syllable.
      final lastIdx = effective.last;
      final last = syllables[lastIdx];
      if (effective.length >= 3) {
        secondary = lastIdx;
      } else {
        final deletedBeforeLast = syllables
            .sublist(0, lastIdx)
            .any((s) => s.deleted && s != syllables.first);
        final geminate =
            last.onset.length == 2 && last.onset[0] == last.onset[1];
        // A sonorant-first cluster is coda+onset, not a true onset
        // cluster (दर्जा, हल्की get no secondary; फ़ैसला, ख़तरा do).
        final clusterFinal =
            last.onset.length >= 2 &&
            !geminate &&
            !const {
              'ɾ',
              'l',
              'm',
              'n',
              'ŋ',
              'ɲ',
              'ɳ',
            }.contains(last.onset.first) &&
            (last.vowel == 'aː' ||
                last.vowel == 'eː' ||
                (last.vowel == 'iː' &&
                    _longVowels.contains(syllables[effective.first].vowel)));
        if (deletedBeforeLast || clusterFinal) secondary = lastIdx;
      }
    }
    return (primary, secondary);
  }

  static const _nasalisedVowel = <String, String>{
    'aː': 'ã',
    'eː': 'ẽː',
    'ɛː': 'ɛ̃',
    'iː': 'ĩ',
    'ɪ': 'ĩ',
    'oː': 'õ',
    'uː': 'ũ',
    'ʊ': 'ʊ̃',
    'ə': 'ə̃',
    'ʌ': 'ʌ̃',
    'ɔː': 'ɔ̃',
    'ɔ': 'ɔ̃',
    'ɛ': 'ɛ̃',
  };

  /// Homorganic nasal for anusvara before a stop, else null (the vowel
  /// itself is nasalised: हिंदी, इंसान, हैं, में type).
  static String? _homorganicNasal(String? nextConsonant) {
    switch (nextConsonant) {
      case 'k':
      case 'kʰ':
      case 'ɡ':
      case 'ɡʰ':
      case 'q':
      case 'x':
      case 'ɣ':
        return 'ŋ';
      case 'c':
      case 'cʰ':
      case 'ɟ':
      case 'ɟʰ':
        return 'ɲ';
      case 'ʈ':
      case 'ʈʰ':
      case 'ɖ':
      case 'ɖʰ':
      case 'r.':
      case 'r.h':
        return 'ɳ';
      case 'p':
      case 'pʰ':
      case 'b':
      case 'bʰ':
      case 'm':
      case 'f':
        return 'm';
      default:
        return null;
    }
  }

  static String _emitOnset(List<String> onset) {
    if (onset.length == 2 &&
        onset[0] == onset[1] &&
        (onset[0] == 'c' || onset[0] == 'k')) {
      return '${onset[0]}ː'; // बच्चा bˈʌcːaː, पक्का pˈʌkːaː
    }
    if (onset.length == 2 &&
        onset[1] == 'j' &&
        const {'k', 'c', 'ʈ', 't', 'p'}.contains(onset[0])) {
      return '${onset[0]}ːj'; // क्या kːjaː, प्यार pːjˈaːɾ
    }
    return onset.join();
  }

  static String _emit(
    String word,
    List<_Syl> syllables,
    int primary,
    int secondary,
  ) {
    final effective = [
      for (var i = 0; i < syllables.length; i++)
        if (!syllables[i].deleted) i,
    ];
    final out = StringBuffer();
    for (var i = 0; i < syllables.length; i++) {
      final syl = syllables[i];
      out.write(_emitOnset(syl.onset));
      if (syl.deleted) continue;
      // Stress mark sits immediately before the vowel nucleus.
      if (i == primary) out.write('ˈ');
      if (i == secondary) out.write('ˌ');
      var vowel = syl.vowel;
      if (syl.inherent) {
        // ʌ in the primary-stressed syllable (and word-initial अ), ə else.
        vowel = (i == primary || syl.initialA) ? 'ʌ' : 'ə';
      }
      // Final ी/ू shorten (टीवी, लड़की), but not before a deleted final
      // schwa consonant (टीम, क़ानून keep length). An unstressed
      // non-initial long i/u also shortens (तफ़सीलात -> tˌəfsilˈaːt).
      final shortenLong =
          (vowel == 'iː' || vowel == 'uː') &&
          (i == syllables.length - 1 ||
              (i != primary &&
                  i != secondary &&
                  effective.isNotEmpty &&
                  i != effective.first));
      if (shortenLong && vowel == 'iː') vowel = 'i';
      if (shortenLong && vowel == 'uː') vowel = 'u';

      String? nasalConsonant;
      if (syl.nasal == 1) {
        final nextOnset =
            i + 1 < syllables.length && syllables[i + 1].onset.isNotEmpty
            ? syllables[i + 1].onset.first
            : null;
        nasalConsonant = _homorganicNasal(nextOnset);
        if (nasalConsonant == null) vowel = _nasalisedVowel[vowel] ?? vowel;
      } else if (syl.nasal == 2) {
        // Chandrabindu: nasalise + shorten; ाँ before a consonant keeps
        // an n (चाँद cˈãnd, पाँच pˈãnc, गाँव ɡˈãnʋ, but माँ mˈã).
        final wasLongA = vowel == 'aː';
        vowel = _nasalisedVowel[vowel] ?? vowel;
        if (wasLongA && i + 1 < syllables.length) nasalConsonant = 'n';
      }
      out.write(vowel);
      if (nasalConsonant != null) out.write(nasalConsonant);
      out.write(syl.coda.join());
    }
    return out.toString();
  }
}

/// One parsed Devanagari syllable: onset consonants + vowel nucleus.
class _Syl {
  _Syl(this.onset, this.vowel, {required this.inherent});

  final List<String> onset;
  final String vowel; // phoneme vowel; 'ə' placeholder when inherent
  final bool inherent;
  final List<String> coda = [];
  int nasal = 0; // 0 none, 1 anusvara ं, 2 chandrabindu ँ
  bool deleted = false; // schwa deletion
  bool initialA = false; // word-initial independent अ
}
