import 'package:audio_box/services/urdu_g2p.dart';
import 'package:flutter_test/flutter_test.dart';

/// Spec test vectors (~/workspace/kokoro-poc/G2P-DART-SPEC.md §9):
/// Urdu -> Devanagari -> phonemes, verified against the reference pipeline.
const vectors = <(String, String, String)>[
  (
    'السلام علیکم، نگران ٹی وی میں خوش آمدید۔ آج کی اہم خبروں میں شامل ہے کہ شہر میں موسم خوشگوار رہے گا اور عوام کو ریلیف دینے کے لیے نئے اقدامات کا اعلان کیا گیا ہے۔ مزید تفصیلات کے لیے دیکھتے رہیے نگران ٹی وی۔',
    'अस्सलामु अलैकुम, निग्रान टीवी में ख़ुश आमदीद। आज की अहम ख़बरों में शामिल है कि शहर में मौसम ख़ुशगवार रहेगा और अवाम को रिलीफ़ देने के लिए नए इक़दामात का ऐलान किया गया है। मज़ीद तफ़सीलात के लिए देखते रहिए निग्रान टीवी।',
    'ˌʌssəlˈaːmʊ ʌlˈɛːkʊm, nɪɡɾˈaːn ʈˈiːʋi mẽː xˈʊʃ ˌaːmdˈiːd ˈaːɟ ki ˈɛhəm xˈʌbɾˌõ mẽː ʃˈaːmɪl hɛː kˈɪ ʃˈʌhəɾ mẽː mˈɔːsəm xˌʊʃəɡʋˈaːɾ ɾəhˈeːɡaː ɔːɾ ʌʋˈaːm koː ɾɪlˈiːf dˈeːneː keː lˈɪeː nˈʌeː ˌɪqdaːmˈaːt kaː ɛːlˈaːn kˈɪjaː ɡˈʌjaː hɛː məzˈiːd tˌəfsilˈaːt keː lˈɪeː dˈeːkʰtˌeː ɾˈʌhɪˌeː nɪɡɾˈaːn ʈˈiːʋi',
  ),
  (
    'رات کے دو بج چکے ہیں، پورا گھر سو رہا ہے، لیکن تم ابھی بھی چھت کو گھور رہے ہو۔',
    'रात के दो बज चुके हैं, पूरा घर सो रहा है, लेकिन तुम अभी भी छत को घूर रहे हो।',
    'ɾˈaːt keː dˈoː bˈʌɟ cˈʊkeː hɛ̃, pˈuːɾaː ɡʰˈʌɾ sˈoː ɾˌəhaː hɛː, lˈeːkɪn tˌʊm ˈʌbʰi bʰˈi cʰˈʌt koː ɡʰˈuːɾ ɾˌəheː hoː',
  ),
  (
    'آج موسم خوشگوار رہے گا اور شہر کے مختلف علاقوں میں ہلکی ہوا چلے گی۔',
    'आज मौसम ख़ुशगवार रहेगा और शहर के मुख़्तलिफ़ इलाक़ों में हल्की हवा चलेगी।',
    'ˈaːɟ mˈɔːsəm xˌʊʃəɡʋˈaːɾ ɾəhˈeːɡaː ɔːɾ ʃˈʌhəɾ keː mˈʊxtəlˌɪf ɪlˈaːqõ mẽː hˈʌlki hˈʌʋaː cəlˈeːɡi',
  ),
  (
    'ٹرک ڈرائیور بڑی سڑک پر گاڑی چلا رہا تھا۔',
    'ट्रक ड्राइवर बड़ी सड़क पर गाड़ी चला रहा था।',
    'ʈɾˈʌk ɖɾˈaːɪʋˌəɾ bˈʌr.i sˈʌr.ək pˈʌɾ ɡˈaːr.i cˈʌlaː ɾˌəhaː tʰaː',
  ),
  (
    'ژالہ باری کے بعد چائے پانی گرم کر کے پلائی گئی۔',
    'ज़ाला-बारी के बाद चाय पानी गर्म करके पिलाई गई।',
    'zˈaːlaːbˈaːɾi keː bˈaːd cˈaːj pˈaːni ɡˈʌrm kˈʌɾkˌeː pɪlˈaːi ɡˈʌi',
  ),
  (
    'میں نے کہا ہے کہ وہ گھر جا رہا ہے اور بچوں نے کھانا کھا لیا ہے۔',
    'मैंने कहा है कि वो घर जा रहा है और बच्चों ने खाना खा लिया है।',
    'mˈɛ̃neː kˈʌhaː hɛː kˈɪ ʋoː ɡʰˈʌɾ ɟˈaː ɾˌəhaː hɛː ɔːɾ bˈʌcːõ nˈeː kʰˈaːnaː kʰˈaː lˈɪjaː hɛː',
  ),
  (
    'آج پچیس دسمبر دو ہزار چھبیس ہے اور درجہ حرارت اٹھارہ ڈگری ہے۔',
    'आज पच्चीस दिसंबर दो हज़ार छब्बीस है और दर्जा-ए-हरारत अठारह डिग्री है।',
    'ˈaːɟ pəcːˈiːs dɪsˈʌmbəɾ dˈoː həzˈaːɾ cʰəbbˈiːs hɛː ɔːɾ dˈʌɾɟaːˈeːhəɾˈaːɾət ʌʈʰˈaːɾəh ɖˈɪɡɾi hɛː',
  ),
  (
    'اس کتاب کی قیمت پانچ سو روپے ہے اور پچاس فیصد رعایت ملے گی۔',
    'इस किताब की क़ीमत पाँच सौ रुपए है और पचास फ़ीसद रियायत मिलेगी।',
    'ˈɪs kɪtˈaːb ki qˈiːmət pˈãnc sˈɔː ɾˈʊpˌeː hɛː ɔːɾ pəcˈaːs fˈiːsəd ɾɪjˈaːjət mɪlˈeːɡi',
  ),
  (
    'اَلسَّلَامُ عَلَیْکُمْ، آپ کیسے ہیں؟',
    'अस्सलामु अलैकुम, आप कैसे हैं?',
    'ˌʌssəlˈaːmʊ ʌlˈɛːkʊm, ˌaːp kˈɛːseː hɛ̃?',
  ),
  (
    'محکمہ موسمیات کے مطابق کل بھی موسم صاف رہے گا، جبکہ درجہ حرارت معمول کے مطابق رہے گا۔',
    'महकम-ए-मौसमियात के मुताबिक़ कल भी मौसम साफ़ रहेगा, जब्कि दर्जा-ए-हरारत मामूल के मुताबिक़ रहेगा।',
    'mˈʌhəkˌəmˈeːmˌɔːsmɪjˈaːt keː mʊtˈaːbɪq kˈʌl bʰˈi mˈɔːsəm sˈaːf ɾəhˈeːɡaː, ɟˈʌbkɪ dˈʌɾɟaːˈeːhəɾˈaːɾət maːmˈuːl keː mʊtˈaːbɪq ɾəhˈeːɡaː',
  ),
  (
    'بچے اسکول جا رہے ہیں اور استاد ان کا انتظار کر رہے ہیں۔',
    'बच्चे स्कूल जा रहे हैं और उस्ताद उनका इंतज़ार कर रहे हैं।',
    'bˈʌcːeː skˈuːl ɟˈaː ɾˌəheː hɛ̃ ɔːɾ ʊstˈaːd ˌʊnkˌaː ˌĩtzˈaːɾ kˈʌɾ ɾˌəheː hɛ̃',
  ),
  (
    'عدالت نے قانون کے مطابق فیصلہ سنایا اور غریب آدمی کو انصاف ملا۔',
    'अदालत ने क़ानून के मुताबिक़ फ़ैसला सुनाया और ग़रीब आदमी को इंसाफ़ मिला।',
    'ʌdˈaːlət nˈeː qaːnˈuːn keː mʊtˈaːbɪq fˈɛːslˌaː sʊnˈaːjaː ɔːɾ ɣəɾˈiːb ˈaːdmˌi koː ĩsˈaːf mˈɪlaː',
  ),
  (
    'بارش کے بعد سیلاب کا خطرہ بڑھ گیا ہے، عوام احتیاط کریں۔',
    'बारिश के बाद सैलाब का ख़तरा बढ़ गया है, अवाम एहतियात करें।',
    'bˈaːɾɪʃ keː bˈaːd sɛːlˈaːb kaː xˈʌtɾˌaː bˈʌr.h ɡˈʌjaː hɛː, ʌʋˈaːm ˌeːhətɪjˈaːt kˈʌɾẽː',
  ),
  (
    'پاکستان کی ٹیم نے آخری اوور میں میچ جیت لیا!',
    'पाकिस्तान की टीम ने आख़िरी ओवर में मैच जीत लिया!',
    'pˌaːkɪstˈaːn ki ʈˈiːm nˈeː ˈaːxɪɾˌi ˈoːʋəɾ mẽː mˈɛːc ɟˈiːt lˈɪjaː!',
  ),
  (
    'ڈاکٹر نے کہا کہ مریض کو آرام اور دوا کی ضرورت ہے۔',
    'डॉक्टर ने कहा कि मरीज़ को आराम और दवा की ज़रूरत है।',
    'ɖˈɔkʈəɾ nˈeː kˈʌhaː kˈɪ məɾˈiːz koː aːɾˈaːm ɔːɾ dˈʌʋaː ki zəɾˈuːɾət hɛː',
  ),
  (
    'لڑکا بڑی گھڑی دیکھ کر پڑھنے بیٹھ گیا۔',
    'लड़का बड़ी घड़ी देखकर पढ़ने बैठ गया।',
    'lˈʌr.kˌaː bˈʌr.i ɡʰˈʌr.i dˈeːkʰəkˌəɾ pˈʌr.hənˌeː bˈɛːʈʰ ɡˈʌjaː',
  ),
  (
    'حکومت نے نئی پالیسی کا اعلان کیا، جس سے مہنگائی میں کمی آئے گی۔',
    'हुकूमत ने नई पॉलिसी का ऐलान किया, जिससे महंगाई में कमी आएगी।',
    'hʊkˈuːmət nˈeː nˈʌi pˈɔlɪsˌi kaː ɛːlˈaːn kˈɪjaː, ɟˈɪssˌeː mˌəhəŋɡˈaːi mẽː kˈʌmi aːˈeːɡi',
  ),
  (
    'شکریہ، خدا حافظ۔ کل پھر ملاقات ہوگی۔',
    'शुक्रिया, ख़ुदा हाफ़िज़। कल फिर मुलाक़ात होगी।',
    'ʃˈʊkɾɪjˌaː, xˈʊdaː hˈaːfɪz kˈʌl pʰˈɪɾ mˌʊlaːqˈaːt hˈoːɡi',
  ),
];

void main() {
  group('spec vectors §9 (exact)', () {
    for (var i = 0; i < vectors.length; i++) {
      final (urdu, dev, ph) = vectors[i];
      test('V${i + 1} transliteration', () {
        expect(UrduG2p.toDevanagari(urdu), dev);
      });
      test('V${i + 1} phonemes', () {
        expect(UrduG2p.phonemes(urdu), ph);
      });
    }
  });

  group('Nigraan greeting sentence', () {
    const urdu = 'السلام علیکم، نگران ٹی وی میں خوش آمدید۔';
    test('Devanagari', () {
      expect(
        UrduG2p.toDevanagari(urdu),
        'अस्सलामु अलैकुम, निग्रान टीवी में ख़ुश आमदीद।',
      );
    });
    test('phonemes (danda dropped, comma kept)', () {
      expect(
        UrduG2p.phonemes(urdu),
        'ˌʌssəlˈaːmʊ ʌlˈɛːkʊm, nɪɡɾˈaːn ʈˈiːʋi mẽː xˈʊʃ ˌaːmdˈiːd',
      );
    });
    test('chunk keeps sentence punctuation as final dot', () {
      expect(UrduG2p.phonemeChunks(urdu), [
        'ˌʌssəlˈaːmʊ ʌlˈɛːkʊm, nɪɡɾˈaːn ʈˈiːʋi mẽː xˈʊʃ ˌaːmdˈiːd.',
      ]);
    });
  });

  group('numbers and symbols', () {
    test('year digits expand to words', () {
      expect(UrduG2p.toDevanagari('2026'), 'दो हज़ार छब्बीस');
      expect(UrduG2p.phonemes('2026'), 'dˈoː həzˈaːɾ cʰəbbˈiːs');
    });
    test('Urdu digits and percent', () {
      expect(UrduG2p.toDevanagari('۵۰٪'), 'पचास फ़ीसद');
      expect(UrduG2p.toDevanagari('50%'), 'पचास फ़ीसद');
    });
    test('currency amount', () {
      expect(UrduG2p.toDevanagari('500 روپے'), 'पाँच सौ रुपए');
    });
    test('decimal', () {
      expect(UrduG2p.toDevanagari('3.5'), 'तीन अशारिया पाँच');
    });
    test('date', () {
      expect(
        UrduG2p.toDevanagari('25 دسمبر 2026'),
        'पच्चीस दिसंबर दो हज़ार छब्बीस',
      );
    });
  });

  group('phonemeChunks', () {
    test('V1 splits into its 3 sentences, each <= 200 chars', () {
      final chunks = UrduG2p.phonemeChunks(vectors[0].$1);
      expect(chunks.length, 3);
      for (final chunk in chunks) {
        expect(chunk.runes.length, lessThanOrEqualTo(200));
        expect(chunk.endsWith('.'), isTrue);
      }
    });
    test('question and exclamation punctuation preserved', () {
      expect(UrduG2p.phonemeChunks('آپ کیسے ہیں؟'), ['ˌaːp kˈɛːseː hɛ̃?']);
      expect(UrduG2p.phonemeChunks('شکریہ!'), ['ʃˈʊkɾɪjˌaː!']);
    });
    test('over-long sentence splits at word boundaries <= 200', () {
      final long = List.filled(
        30,
        'آج موسم خوشگوار رہے گا اور شہر کے مختلف علاقوں میں ہلکی ہوا چلے گی',
      ).join('، ');
      final chunks = UrduG2p.phonemeChunks('$long۔');
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        expect(chunk.runes.length, lessThanOrEqualTo(200));
      }
    });
    test('empty input', () {
      expect(UrduG2p.phonemeChunks(''), isEmpty);
      expect(UrduG2p.phonemes(''), '');
      expect(UrduG2p.toDevanagari(''), '');
    });
  });

  group('rules beyond the lexicon', () {
    test('nukta, flap and clusters', () {
      expect(UrduG2p.phonemes('لڑکا'), 'lˈʌr.kˌaː');
      expect(UrduG2p.phonemes('قانون'), 'qaːnˈuːn');
      expect(UrduG2p.phonemes('اسکول'), 'skˈuːl');
    });
    test('nasalisation: homorganic vs vowel nasalisation', () {
      expect(UrduG2p.phonemes('رنگ'), 'ɾˈʌŋɡ');
      expect(UrduG2p.phonemes('ہندی'), 'hˈĩdi');
      expect(UrduG2p.phonemes('چاند'), 'cˈãnd');
      expect(UrduG2p.phonemes('پانچ'), 'pˈãnc');
    });
    test('diacritics give same greeting as plain spelling', () {
      expect(
        UrduG2p.phonemes('اَلسَّلَامُ عَلَیْکُمْ'),
        UrduG2p.phonemes('السلام علیکم'),
      );
    });
    test('unknown word falls back to letter rules, no Urdu leaks out', () {
      final ph = UrduG2p.phonemes('کتابچہ');
      expect(ph, isNotEmpty);
      expect(RegExp(r'[\u0600-\u06FF]').hasMatch(ph), isFalse);
      expect(ph.contains('ˈ'), isTrue);
    });
    test('Devanagari input passes through stage 1', () {
      expect(UrduG2p.toDevanagari('निग्रान टीवी'), 'निग्रान टीवी');
      expect(UrduG2p.phonemes('निग्रान टीवी'), 'nɪɡɾˈaːn ʈˈiːʋi');
    });
    test('homographs: کیا question vs verb, سو hundred vs sleep', () {
      expect(UrduG2p.toDevanagari('کیا حال ہے؟'), 'क्या हाल है?');
      expect(UrduG2p.toDevanagari('اعلان کیا گیا'), 'ऐलान किया गया');
      expect(UrduG2p.toDevanagari('پانچ سو'), 'पाँच सौ');
      expect(UrduG2p.toDevanagari('گھر سو رہا ہے'), 'घर सो रहा है');
    });
  });
}
