/// Caption script enforcement for Viral Clips (v1.0.27 fix).
///
/// Shikayat: Urdu video ki captions Roman/Hindi mein aa rahi theen.
/// Asal wajah: ClippingScreen ka default lang 'en' tha (baqi caption
/// screens 'ur' hain), is liye Urdu awaaz Whisper ko lang='en' ke
/// saath jati thi aur woh Roman/Hindi-style transcript wapas karta
/// tha — aur pipeline mein kahin script check hi nahi tha, jo aya
/// wohi burn ho gaya.
///
/// Ye file woh hifazat hai, pure Dart (unit-testable):
///  * Urdu mode: captions SIRF Urdu script mein. Model Roman Urdu
///    de to dictionary + phonetic rules se Urdu script banta hai,
///    Devanagari (Hindi) de to woh bhi Urdu script mein badal jata
///    hai — Hindi script kabhi screen par nahi aati.
///  * English mode: Devanagari Roman mein badal jati hai, Latin
///    text waisa hi rehta hai. (Urdu-script transcript ko English
///    mein badalna translation hai — woh ClippingService ML Kit se
///    karta hai, ye file sirf script saaf karti hai.)
library;

class CaptionScript {
  CaptionScript._();

  /// Sirf 'ur' / 'en' qabool hain — 'hi' ya koi aur value kabhi
  /// transcription ko nahi jayegi, default Urdu hai.
  static String normalizeLang(String? lang) => lang == 'en' ? 'en' : 'ur';

  static bool hasDevanagari(String text) =>
      text.runes.any((r) => r >= 0x0900 && r <= 0x097F);

  static bool hasArabicScript(String text) => text.runes.any(
    (r) =>
        (r >= 0x0600 && r <= 0x06FF) ||
        (r >= 0x0750 && r <= 0x077F) ||
        (r >= 0x08A0 && r <= 0x08FF) ||
        (r >= 0xFB50 && r <= 0xFDFF) ||
        (r >= 0xFE70 && r <= 0xFEFF),
  );

  static bool hasLatin(String text) => text.runes.any(
    (r) => (r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A),
  );

  /// Zyada tar alfaaz Arabic/Urdu script mein hain?
  /// (English mode mein translation ki zaroorat pehchanne ke liye.)
  static bool mostlyArabicScript(String text) {
    var arabic = 0;
    var latin = 0;
    for (final word in text.split(RegExp(r'\s+'))) {
      if (hasArabicScript(word)) {
        arabic++;
      } else if (hasLatin(word) || hasDevanagari(word)) {
        latin++;
      }
    }
    return arabic > 0 && arabic >= latin;
  }

  /// [lang] ke mutabiq caption text saaf karo. Devanagari dono
  /// modes mein khatam ho jati hai; Urdu mode mein Latin alfaaz
  /// bhi Urdu script mein badal jate hain.
  static String forLanguage(String text, String lang) {
    if (text.trim().isEmpty) return text;
    final mode = normalizeLang(lang);
    if (mode == 'ur') {
      var out = hasDevanagari(text) ? devanagariToUrdu(text) : text;
      if (hasLatin(out)) out = romanUrduToUrdu(out);
      // Urdu punctuation: sawaliya aur comma Urdu wale.
      out = out.replaceAll('?', '؟').replaceAll(',', '،');
      return out;
    }
    // English: Hindi script Roman mein, baqi waisa hi.
    return hasDevanagari(text) ? devanagariToRoman(text) : text;
  }

  /// Sirf Devanagari khatam karo, script baqi waisi hi rakho
  /// (title/reason jaisi UI text ke liye, jahan English wajah
  /// ko Urdu script mein phonetic karna ghalat hoga).
  static String stripDevanagari(String text) {
    if (!hasDevanagari(text)) return text;
    return hasArabicScript(text)
        ? devanagariToUrdu(text)
        : devanagariToRoman(text);
  }

  // ----------------------------------------------------------------
  // Devanagari -> Urdu script
  // ----------------------------------------------------------------

  static const Map<int, String> _devConsonantUrdu = {
    0x0915: 'ک', // क
    0x0916: 'کھ', // ख
    0x0917: 'گ', // ग
    0x0918: 'گھ', // घ
    0x0919: 'ن', // ङ
    0x091A: 'چ', // च
    0x091B: 'چھ', // छ
    0x091C: 'ج', // ज
    0x091D: 'جھ', // झ
    0x091E: 'ن', // ञ
    0x091F: 'ٹ', // ट
    0x0920: 'ٹھ', // ठ
    0x0921: 'ڈ', // ड
    0x0922: 'ڈھ', // ढ
    0x0923: 'ن', // ण
    0x0924: 'ت', // त
    0x0925: 'تھ', // थ
    0x0926: 'د', // द
    0x0927: 'دھ', // ध
    0x0928: 'ن', // न
    0x092A: 'پ', // प
    0x092B: 'پھ', // फ
    0x092C: 'ب', // ब
    0x092D: 'بھ', // भ
    0x092E: 'م', // म
    0x092F: 'ی', // य
    0x0930: 'ر', // र
    0x0932: 'ل', // ल
    0x0935: 'و', // व
    0x0936: 'ش', // श
    0x0937: 'ش', // ष
    0x0938: 'س', // स
    0x0939: 'ہ', // ह
    0x0958: 'ق', // क़
    0x0959: 'خ', // ख़
    0x095A: 'غ', // ग़
    0x095B: 'ز', // ज़
    0x095C: 'ڑ', // ड़
    0x095D: 'ڑھ', // ढ़
    0x095E: 'ف', // फ़
    0x095F: 'ی', // य़
  };

  /// Nukta (U+093C) lagne par pichla harf in mein badalta hai:
  /// ड़ -> ڑ, क़ -> ق, ख़ -> خ, ग़ -> غ, ज़ -> ز, फ़ -> ف.
  static const Map<String, String> _nuktaUrdu = {
    'ک': 'ق',
    'کھ': 'خ',
    'گ': 'غ',
    'ج': 'ز',
    'ڈ': 'ڑ',
    'ڈھ': 'ڑھ',
    'پھ': 'ف',
  };

  static const Map<int, String> _devVowelUrdu = {
    0x0905: 'ا', // अ
    0x0906: 'آ', // आ
    0x0907: 'ا', // इ (اس، ان)
    0x0908: 'ای', // ई
    0x0909: 'ا', // उ (اس، ادھر)
    0x090A: 'او', // ऊ
    0x090B: 'ر', // ऋ
    0x090F: 'اے', // ए
    0x0910: 'اے', // ऐ
    0x0913: 'او', // ओ
    0x0914: 'او', // औ
  };

  static const Map<int, String> _devMatraUrdu = {
    0x093E: 'ا', // ा
    0x093F: '', // ि — chhoti zer, Urdu captions mein nahi likhte
    0x0940: 'ی', // ी
    0x0941: '', // ु — chhota pesh nahi likhte
    0x0942: 'و', // ू
    0x0943: 'ر', // ृ
    0x0947: 'ے', // े
    0x0948: 'ے', // ै
    0x094B: 'و', // ो
    0x094C: 'و', // ौ
    0x0902: 'ں', // ं
    0x0901: 'ں', // ँ
    0x0903: 'ہ', // ः
  };

  /// Aam alfaaz jin ki Urdu spelling harf-ba-harf tabdeeli se
  /// nahi banti (हाल -> حال, na ke ہال; ज़रूर -> ضرور).
  static const Map<String, String> _devWordUrdu = {
    'हाल': 'حال',
    'ख़बर': 'خبر',
    'वक़्त': 'وقت',
    'वक्त': 'وقت',
    'मतलब': 'مطلب',
    'ज़रूर': 'ضرور',
    'मुश्किल': 'مشکل',
    'ज़िंदगी': 'زندگی',
    'मोहब्बत': 'محبت',
    'ख़ुदा': 'خدا',
    'अल्लाह': 'اللہ',
    'शुक्रिया': 'شکریہ',
    'मेहरबानी': 'مہربانی',
    'नमाज़': 'نماز',
    'रोज़ा': 'روزہ',
    'मस्जिद': 'مسجد',
    'किताब': 'کتاب',
    'क़लम': 'قلم',
    'तस्वीर': 'تصویر',
    'आवाज़': 'آواز',
    'ग़लत': 'غلط',
    'सही': 'صحیح',
    'ख़ास': 'خاص',
    'आम': 'عام',
    'पैसा': 'پیسہ',
    'पैसे': 'پیسے',
    'मुफ़्त': 'مفت',
    'राज़': 'راز',
    'बच्चा': 'بچہ',
    'बच्चे': 'بچے',
    'औरत': 'عورت',
    'सुबह': 'صبح',
    'ज़रूरी': 'ضروری',
    'मेहनत': 'محنت',
    'कामयाबी': 'کامیابی',
    'कामयाब': 'کامیاب',
    'इंतज़ार': 'انتظار',
    'ख़याल': 'خیال',
    'ख़बरदार': 'خبردار',
    'होशियार': 'ہوشیار',
    'बेवक़ूफ़': 'بیوقوف',
    'हैरान': 'حیران',
    'नाराज़': 'ناراض',
    'ख़ुश': 'خوش',
    'अक्सर': 'اکثر',
    'क्योंकि': 'کیونکہ',
    'इसलिए': 'اسلیے',
    'बिल्कुल': 'بالکل',
    'सिर्फ़': 'صرف',
    'चाहिए': 'چاہیے',
    'शायद': 'شاید',
    'क़ुरान': 'قرآن',
    'रमज़ान': 'رمضان',
    'ईद': 'عید',
    'दुआ': 'دعا',
  };

  /// Devanagari text ko Urdu script mein badlo (woh alfaaz, sirf
  /// script badli — क्या हाल है -> کیا حال ہے). Latin/Urdu hissa
  /// waisa hi rehta hai.
  static String devanagariToUrdu(String text) {
    // Pehle aam alfaaz ki sahi Urdu spelling, baqi harf-ba-harf.
    text = text.replaceAllMapped(RegExp(r'[\u0900-\u097F]+'), (m) {
      final word = m.group(0)!;
      return _devWordUrdu[word] ?? word;
    });
    final out = <String>[];
    for (final rune in text.runes) {
      if (rune >= 0x0966 && rune <= 0x096F) {
        // Devanagari ank -> Urdu ank ۰-۹
        out.add(String.fromCharCode(0x06F0 + rune - 0x0966));
      } else if (_devConsonantUrdu.containsKey(rune)) {
        out.add(_devConsonantUrdu[rune]!);
      } else if (_devVowelUrdu.containsKey(rune)) {
        out.add(_devVowelUrdu[rune]!);
      } else if (_devMatraUrdu.containsKey(rune)) {
        out.add(_devMatraUrdu[rune]!);
      } else if (rune == 0x093C) {
        // Nukta: pichla harf badlo.
        if (out.isNotEmpty && _nuktaUrdu.containsKey(out.last)) {
          out[out.length - 1] = _nuktaUrdu[out.last]!;
        }
      } else if (rune == 0x094D || rune == 0x093D) {
        // Halant / avagraha: Urdu mein alag nishan nahi.
      } else if (rune == 0x0964 || rune == 0x0965) {
        out.add('۔'); // danda
      } else if (rune >= 0x0900 && rune <= 0x097F) {
        // Baqi Devanagari nishan gira do — Hindi kabhi na dikhe.
      } else {
        out.add(String.fromCharCode(rune));
      }
    }
    return out.join();
  }

  // ----------------------------------------------------------------
  // Devanagari -> Roman (English mode ka aakhri sahara)
  // ----------------------------------------------------------------

  static const Map<int, String> _devConsonantRoman = {
    0x0915: 'k',
    0x0916: 'kh',
    0x0917: 'g',
    0x0918: 'gh',
    0x0919: 'n',
    0x091A: 'ch',
    0x091B: 'chh',
    0x091C: 'j',
    0x091D: 'jh',
    0x091E: 'n',
    0x091F: 't',
    0x0920: 'th',
    0x0921: 'd',
    0x0922: 'dh',
    0x0923: 'n',
    0x0924: 't',
    0x0925: 'th',
    0x0926: 'd',
    0x0927: 'dh',
    0x0928: 'n',
    0x092A: 'p',
    0x092B: 'ph',
    0x092C: 'b',
    0x092D: 'bh',
    0x092E: 'm',
    0x092F: 'y',
    0x0930: 'r',
    0x0932: 'l',
    0x0935: 'v',
    0x0936: 'sh',
    0x0937: 'sh',
    0x0938: 's',
    0x0939: 'h',
    0x0958: 'q',
    0x0959: 'kh',
    0x095A: 'gh',
    0x095B: 'z',
    0x095C: 'r',
    0x095D: 'rh',
    0x095E: 'f',
    0x095F: 'y',
  };

  static const Map<String, String> _nuktaRoman = {
    'k': 'q',
    'kh': 'kh',
    'g': 'gh',
    'j': 'z',
    'd': 'r',
    'dh': 'rh',
    'ph': 'f',
  };

  static const Map<int, String> _devVowelRoman = {
    0x0905: 'a',
    0x0906: 'aa',
    0x0907: 'i',
    0x0908: 'ee',
    0x0909: 'u',
    0x090A: 'oo',
    0x090B: 'ri',
    0x090F: 'e',
    0x0910: 'ai',
    0x0913: 'o',
    0x0914: 'au',
  };

  static const Map<int, String> _devMatraRoman = {
    0x093E: 'aa',
    0x093F: 'i',
    0x0940: 'ee',
    0x0941: 'u',
    0x0942: 'oo',
    0x0943: 'ri',
    0x0947: 'e',
    0x0948: 'ai',
    0x094B: 'o',
    0x094C: 'au',
    0x0902: 'n',
    0x0901: 'n',
    0x0903: 'h',
  };

  /// Devanagari ko Roman mein likho (क्या हाल है -> kya haal hai).
  /// Har harf ke saath chhupa 'a' matra/halant par badal jata hai,
  /// lafz ke aakhir wala 'a' gir jata hai (haal, na ke haala).
  static String devanagariToRoman(String text) {
    final runes = text.runes.toList();
    final out = StringBuffer();
    var pendingA = false; // pichle harf ka chhupa 'a' abhi baqi hai
    void flushA() {
      if (pendingA) {
        out.write('a');
        pendingA = false;
      }
    }

    // Lafz ke aakhir ki lambi 'aa' chhoti ho jati hai
    // (क्या -> kya, खाना -> khana; beech ki haal wali rehti hai).
    void trimFinalAa() {
      final s = out.toString();
      if (s.endsWith('aa') && s.length > 2) {
        out.clear();
        out.write(s.substring(0, s.length - 1));
      }
    }

    for (var i = 0; i < runes.length; i++) {
      final rune = runes[i];
      if (_devConsonantRoman.containsKey(rune)) {
        flushA();
        out.write(_devConsonantRoman[rune]);
        pendingA = true;
      } else if (_devMatraRoman.containsKey(rune)) {
        pendingA = false; // matra chhupe 'a' ki jagah leta hai
        out.write(_devMatraRoman[rune]);
      } else if (_devVowelRoman.containsKey(rune)) {
        flushA();
        out.write(_devVowelRoman[rune]);
      } else if (rune == 0x094D) {
        pendingA = false; // halant: koi vowel nahi
      } else if (rune == 0x093C) {
        // Nukta: aakhri consonant badlo (pendingA abhi likha nahi).
        final s = out.toString();
        for (final e in _nuktaRoman.entries) {
          if (s.endsWith(e.key)) {
            out.clear();
            out.write(s.substring(0, s.length - e.key.length));
            out.write(e.value);
            break;
          }
        }
      } else if (rune >= 0x0966 && rune <= 0x096F) {
        flushA();
        out.write(rune - 0x0966);
      } else if (rune >= 0x0900 && rune <= 0x097F) {
        // Baqi Devanagari nishan gira do.
      } else {
        // Space/punctuation: lafz khatam, aakhri chhupa 'a' girta
        // hai (haal) — lekin ek-harf wale lafz par rehta hai.
        pendingA = false;
        trimFinalAa();
        out.write(String.fromCharCode(rune));
      }
    }
    trimFinalAa();
    return out.toString();
  }

  // ----------------------------------------------------------------
  // Roman Urdu -> Urdu script
  // ----------------------------------------------------------------

  /// Aam Roman Urdu alfaaz ki dictionary — yehi alfaaz captions
  /// mein sab se zyada aate hain, in ki sahi Urdu spelling
  /// phonetic rules se hamesha nahi banti (ہے، میں، کیوں…).
  static const Map<String, String> _romanDict = {
    'mein': 'میں',
    'main': 'میں',
    'hum': 'ہم',
    'tum': 'تم',
    'aap': 'آپ',
    'woh': 'وہ',
    'wo': 'وہ',
    'ye': 'یہ',
    'yeh': 'یہ',
    'is': 'اس',
    'us': 'اس',
    'in': 'ان',
    'un': 'ان',
    'mera': 'میرا',
    'meri': 'میری',
    'mere': 'میرے',
    'tera': 'تیرا',
    'teri': 'تیری',
    'apna': 'اپنا',
    'apni': 'اپنی',
    'apne': 'اپنے',
    'koi': 'کوئی',
    'kuch': 'کچھ',
    'sab': 'سب',
    'har': 'ہر',
    'jo': 'جو',
    'jis': 'جس',
    'kya': 'کیا',
    'kyun': 'کیوں',
    'kyon': 'کیوں',
    'kaise': 'کیسے',
    'kaisa': 'کیسا',
    'kaisi': 'کیسی',
    'kab': 'کب',
    'kahan': 'کہاں',
    'kidhar': 'کدھر',
    'kitna': 'کتنا',
    'kitni': 'کتنی',
    'kitne': 'کتنے',
    'kaun': 'کون',
    'kis': 'کس',
    'wala': 'والا',
    'wali': 'والی',
    'wale': 'والے',
    'ka': 'کا',
    'ki': 'کی',
    'ke': 'کے',
    'ko': 'کو',
    'se': 'سے',
    'par': 'پر',
    'ne': 'نے',
    'tak': 'تک',
    'baad': 'بعد',
    'pehle': 'پہلے',
    'upar': 'اوپر',
    'neeche': 'نیچے',
    'andar': 'اندر',
    'bahar': 'باہر',
    'saath': 'ساتھ',
    'baghair': 'بغیر',
    'liye': 'لیے',
    'hai': 'ہے',
    'hain': 'ہیں',
    'tha': 'تھا',
    'thi': 'تھی',
    'thay': 'تھے',
    'ho': 'ہو',
    'hon': 'ہوں',
    'hoga': 'ہوگا',
    'hogi': 'ہوگی',
    'hona': 'ہونا',
    'hota': 'ہوتا',
    'hoti': 'ہوتی',
    'nahi': 'نہیں',
    'nahin': 'نہیں',
    'na': 'نہ',
    'mat': 'مت',
    'haan': 'ہاں',
    'ji': 'جی',
    'bilkul': 'بالکل',
    'sirf': 'صرف',
    'bhi': 'بھی',
    'hi': 'ہی',
    'to': 'تو',
    'aur': 'اور',
    'ya': 'یا',
    'lekin': 'لیکن',
    'magar': 'مگر',
    'kyunke': 'کیونکہ',
    'kyunki': 'کیونکہ',
    'isliye': 'اسلیے',
    'warna': 'ورنہ',
    'agar': 'اگر',
    'jab': 'جب',
    'tab': 'تب',
    'ab': 'اب',
    'abhi': 'ابھی',
    'phir': 'پھر',
    'kabhi': 'کبھی',
    'hamesha': 'ہمیشہ',
    'aksar': 'اکثر',
    'jaldi': 'جلدی',
    'bohat': 'بہت',
    'bahut': 'بہت',
    'acha': 'اچھا',
    'accha': 'اچھا',
    'theek': 'ٹھیک',
    'sahi': 'صحیح',
    'galat': 'غلط',
    'ghalat': 'غلط',
    'zaroor': 'ضرور',
    'shayad': 'شاید',
    'matlab': 'مطلب',
    'waqt': 'وقت',
    'din': 'دن',
    'raat': 'رات',
    'aaj': 'آج',
    'kal': 'کل',
    'subah': 'صبح',
    'shaam': 'شام',
    'log': 'لوگ',
    'aadmi': 'آدمی',
    'aurat': 'عورت',
    'bacha': 'بچہ',
    'bachay': 'بچے',
    'dost': 'دوست',
    'ghar': 'گھر',
    'kaam': 'کام',
    'paisa': 'پیسہ',
    'paisay': 'پیسے',
    'paise': 'پیسے',
    'muft': 'مفت',
    'raaz': 'راز',
    'khabar': 'خبر',
    'video': 'ویڈیو',
    'channel': 'چینل',
    'subscribe': 'سبسکرائب',
    'like': 'لائک',
    'share': 'شیئر',
    'comment': 'کمنٹ',
    'mobile': 'موبائل',
    'phone': 'فون',
    'internet': 'انٹرنیٹ',
    'duniya': 'دنیا',
    'zindagi': 'زندگی',
    'mohabbat': 'محبت',
    'dil': 'دل',
    'baat': 'بات',
    'sawal': 'سوال',
    'jawab': 'جواب',
    'sach': 'سچ',
    'jhoot': 'جھوٹ',
    'khuda': 'خدا',
    'allah': 'اللہ',
    'inshallah': 'انشاءاللہ',
    'mashallah': 'ماشاءاللہ',
    'karna': 'کرنا',
    'karo': 'کرو',
    'karen': 'کریں',
    'kiya': 'کیا',
    'gaya': 'گیا',
    'gayi': 'گئی',
    'aaya': 'آیا',
    'aayi': 'آئی',
    'raha': 'رہا',
    'rahi': 'رہی',
    'rahe': 'رہے',
    'dekho': 'دیکھو',
    'dekhen': 'دیکھیں',
    'dekha': 'دیکھا',
    'suno': 'سنو',
    'sunen': 'سنیں',
    'batao': 'بتاؤ',
    'bataen': 'بتائیں',
    'samjho': 'سمجھو',
    'chahiye': 'چاہیے',
    'sakta': 'سکتا',
    'sakti': 'سکتی',
    'milta': 'ملتا',
    'karte': 'کرتے',
    'karta': 'کرتا',
    'karti': 'کرتی',
    'jata': 'جاتا',
    'aata': 'آتا',
    'leta': 'لیتا',
    'deta': 'دیتا',
    'bolta': 'بولتا',
    'socho': 'سوچو',
    'ruko': 'رکو',
    'chalo': 'چلو',
    'bhool': 'بھول',
    'yaad': 'یاد',
    'khayal': 'خیال',
    'intezaar': 'انتظار',
    'koshish': 'کوشش',
    'mehnat': 'محنت',
    'kamyabi': 'کامیابی',
    'kamyab': 'کامیاب',
    'mushkil': 'مشکل',
    'aasan': 'آسان',
    'zaroori': 'ضروری',
    'khaas': 'خاص',
    'aam': 'عام',
    'naya': 'نیا',
    'purana': 'پرانا',
    'bara': 'بڑا',
    'chota': 'چھوٹا',
    'chhota': 'چھوٹا',
    'ek': 'ایک',
    'do': 'دو',
    'teen': 'تین',
    'char': 'چار',
    'paanch': 'پانچ',
    'cheh': 'چھ',
    'saat': 'سات',
    'aath': 'آٹھ',
    'nau': 'نو',
    'das': 'دس',
    'news': 'نیوز',
    'tv': 'ٹیوی',
    'youtube': 'یوٹیوب',
    'online': 'آن لائن',
    'free': 'فری',
    'time': 'ٹائم',
    'minute': 'منٹ',
    'second': 'سیکنڈ',
    'ghanta': 'گھنٹہ',
    'hafta': 'ہفتہ',
    'mahina': 'مہینہ',
    'saal': 'سال',
    'umar': 'عمر',
    'naam': 'نام',
    'shehar': 'شہر',
    'gaon': 'گاؤں',
    'mulk': 'ملک',
    'pakistan': 'پاکستان',
    'urdu': 'اردو',
    'english': 'انگلش',
    'hindi': 'ہندی',
    'quran': 'قرآن',
    'namaz': 'نماز',
    'roza': 'روزہ',
    'eid': 'عید',
    'ramzan': 'رمضان',
    'masjid': 'مسجد',
    'school': 'اسکول',
    'college': 'کالج',
    'maa': 'ماں',
    'baap': 'باپ',
    'bhai': 'بھائی',
    'behen': 'بہن',
    'beta': 'بیٹا',
    'beti': 'بیٹی',
    'biwi': 'بیوی',
    'ammi': 'امی',
    'abbu': 'ابو',
    'khush': 'خوش',
    'naraz': 'ناراض',
    'pareshan': 'پریشان',
    'hairan': 'حیران',
    'khabardar': 'خبردار',
    'hoshiyar': 'ہوشیار',
    'pagal': 'پاگل',
    'bewakoof': 'بیوقوف',
    'haal': 'حال',
    'shukriya': 'شکریہ',
    'meherbani': 'مہربانی',
    'assalamualaikum': 'السلام علیکم',
    'walaikumassalam': 'وعلیکم السلام',
    'hafiz': 'حافظ',
    'rehmat': 'رحمت',
    'barkat': 'برکت',
    'dua': 'دعا',
    'duayen': 'دعائیں',
    'salam': 'سلام',
    'khana': 'کھانا',
    'pani': 'پانی',
    'chai': 'چائے',
    'roti': 'روٹی',
    'sabzi': 'سبزی',
    'gosht': 'گوشت',
    'doodh': 'دودھ',
    'dahi': 'دہی',
    'makhan': 'مکھن',
    'cheeni': 'چینی',
    'namak': 'نمک',
    'mirchi': 'مرچی',
    'bazaar': 'بازار',
    'dukaan': 'دوکان',
    'sadak': 'سڑک',
    'gaari': 'گاڑی',
    'car': 'کار',
    'bus': 'بس',
    'train': 'ٹرین',
    'jahaz': 'جہاز',
    'safar': 'سفر',
    'manzil': 'منزل',
    'rasta': 'راستہ',
    'darwaza': 'دروازہ',
    'khidki': 'کھڑکی',
    'kamra': 'کمرہ',
    'kursi': 'کرسی',
    'mez': 'میز',
    'kitaab': 'کتاب',
    'kalam': 'قلم',
    'kaghaz': 'کاغذ',
    'tasveer': 'تصویر',
    'awaaz': 'آواز',
    'geet': 'گیت',
    'gana': 'گانا',
    'film': 'فلم',
    'drama': 'ڈرامہ',
    'khel': 'کھیل',
    'cricket': 'کرکٹ',
    'match': 'میچ',
    'jeet': 'جیت',
    'haar': 'ہار',
    'khiladi': 'کھلاڑی',
    'team': 'ٹیم',
  };

  /// Roman Urdu text ko Urdu script mein badlo. Har lafz pehle
  /// dictionary mein, na mile to phonetic rules se (kh -> کھ,
  /// sh -> ش, lambi vowel aa/ee/oo, chhoti vowel beech mein
  /// girti hai jaise Urdu likhai mein hota hai). Urdu script,
  /// ank aur punctuation waisay hi rehte hain.
  static String romanUrduToUrdu(String text) {
    return text.replaceAllMapped(RegExp(r"[A-Za-z][A-Za-z']*"), (m) {
      final word = m.group(0)!;
      final lower = word.toLowerCase().replaceAll("'", '');
      return _romanDict[lower] ?? _phoneticWord(lower);
    });
  }

  static const Map<String, String> _digraphUrdu = {
    'chh': 'چھ',
    'kh': 'کھ',
    'gh': 'غ',
    'bh': 'بھ',
    'ph': 'پھ',
    'th': 'تھ',
    'dh': 'دھ',
    'rh': 'ڑھ',
    'jh': 'جھ',
    'sh': 'ش',
    'zh': 'ژ',
    'ch': 'چ',
    'ng': 'نگ',
  };

  static const Map<String, String> _letterUrdu = {
    'b': 'ب',
    'c': 'ک',
    'd': 'د',
    'f': 'ف',
    'g': 'گ',
    'h': 'ہ',
    'j': 'ج',
    'k': 'ک',
    'l': 'ل',
    'm': 'م',
    'n': 'ن',
    'p': 'پ',
    'q': 'ق',
    'r': 'ر',
    's': 'س',
    't': 'ت',
    'v': 'و',
    'w': 'و',
    'x': 'کس',
    'y': 'ی',
    'z': 'ز',
  };

  static String _phoneticWord(String w) {
    final out = StringBuffer();
    var i = 0;
    bool isVowelAt(int j) => j < w.length && 'aeiou'.contains(w[j]);
    while (i < w.length) {
      // Digraphs pehle (chh, kh, sh…).
      var matched = false;
      for (final len in const [3, 2]) {
        if (i + len <= w.length) {
          final d = _digraphUrdu[w.substring(i, i + len)];
          if (d != null) {
            out.write(d);
            i += len;
            matched = true;
            break;
          }
        }
      }
      if (matched) continue;
      final c = w[i];
      final rest = w.substring(i);
      if (rest.startsWith('aa')) {
        out.write(i == 0 ? 'آ' : 'ا');
        i += 2;
      } else if (rest.startsWith('ee') || rest.startsWith('ii')) {
        out.write(i == 0 ? 'ای' : 'ی');
        i += 2;
      } else if (rest.startsWith('oo') || rest.startsWith('uu')) {
        out.write(i == 0 ? 'او' : 'و');
        i += 2;
      } else if (rest.startsWith('ai')) {
        out.write(i == 0 ? 'اے' : 'ے');
        i += 2;
      } else if (rest.startsWith('au')) {
        out.write(i == 0 ? 'او' : 'و');
        i += 2;
      } else if (c == 'a') {
        // Shuru/aakhir par ا, beech mein chhoti zer girti hai
        // (karna -> کرنا, samajh -> سمجھ).
        if (i == 0 || i == w.length - 1) out.write('ا');
        i++;
      } else if (c == 'e') {
        out.write(i == w.length - 1 ? 'ے' : (i == 0 ? 'اے' : 'ی'));
        i++;
      } else if (c == 'i') {
        if (i == 0) {
          out.write('ا');
        } else if (i == w.length - 1) {
          out.write('ی');
        } // beech ki chhoti zer girti hai (dil -> دل)
        i++;
      } else if (c == 'o' || c == 'u') {
        if (i == 0) {
          out.write('او');
        } else if (c == 'o' || i == w.length - 1) {
          out.write('و');
        } // beech ka chhota pesh girta hai (khud -> خود phir bhi و
        // aata hai kyunki 'u' ke baad aakhir qareeb hai — aam
        // alfaaz dictionary mein hain, ye sirf sahara hai)
        i++;
      } else if (c == 'y') {
        out.write('ی');
        i++;
        // y ke baad vowel ho to woh apni jagah likha jayega.
        if (!isVowelAt(i) && i < w.length) {
          // kuch nahi
        }
      } else {
        final letter = _letterUrdu[c];
        if (letter != null) out.write(letter);
        i++;
        // Dohra harf (ll, ss) Urdu mein ek hi likha jata hai.
        if (i < w.length && w[i] == c && !_digraphUrdu.containsKey('$c$c')) {
          i++;
        }
      }
    }
    final result = out.toString();
    return result.isEmpty ? w : result;
  }
}
