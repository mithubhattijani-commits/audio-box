/// PDF tools page-plan logic — Flutter integration ke liye tayyar copy.
/// Python prototype (pdf_tools_plan.py) ka Dart mirror, koi dependency nahi.
/// Asal PDF engine (pdfrx / pdf_manipulator / printing) is plan ko execute
/// karega; plan/UI/coins engine se alag hain taake engine badalna asan ho.
/// NOTE: is machine par Dart nahi, ye file compile-test nahi hui — agli
/// build se pehle `dart analyze` lazmi chalana.

library;
class PageRef {
  final int source; // kis input file se (0-based)
  final int page; // us file ka page (0-based)
  final int rotation; // 0/90/180/270
  const PageRef(this.source, this.page, [this.rotation = 0]);
}

class PdfPlan {
  final String tool;
  final List<List<PageRef>> outputs; // har output file ke pages
  final int coins;
  const PdfPlan(this.tool, this.outputs, this.coins);
  int get outputCount => outputs.length;
  int get totalPages => outputs.fold(0, (s, o) => s + o.length);
}

/// tool -> [base, perUnit, cap]. Koi tool free nahi, price modest.
const Map<String, List<int>> coinTable = {
  'merge': [10, 0, 10],
  'split': [10, 0, 10],
  'extract': [10, 0, 10],
  'delete_pages': [5, 0, 5],
  'rotate': [5, 0, 5],
  'reorder': [5, 0, 5],
  'image_to_pdf': [10, 1, 30],
  'pdf_to_image': [10, 1, 40],
  'compress': [15, 0, 15],
  'watermark': [10, 0, 10],
  'page_numbers': [5, 0, 5],
  'protect': [10, 0, 10],
};

int coinCost(String tool, {int units = 1, bool isAdmin = false}) {
  if (isAdmin) return 0; // admin unlimited
  final row = coinTable[tool];
  if (row == null) throw ArgumentError('unknown tool: $tool');
  if (units < 1) throw ArgumentError('units kam az kam 1 ho');
  final total = row[0] + row[1] * units;
  return total > row[2] ? row[2] : total;
}

/// Fail ya zero output par coins wapas (Viral Clips wala rule).
bool shouldRefund({required bool succeeded, required int outputCount}) =>
    !succeeded || outputCount < 1;

/// '1-3,5,8-10' -> [0,1,2,4,7,8,9] (0-based, order mehfooz, dup hata).
List<int> parsePageRange(String text, int totalPages) {
  if (totalPages < 1) throw ArgumentError('PDF mein koi page nahi hai');
  if (text.trim().isEmpty) {
    throw ArgumentError('Page number likhen, masalan 1-3,5');
  }
  final pages = <int>[];
  final seen = <int>{};
  for (final part in text.replaceAll(' ', '').split(',')) {
    if (part.isEmpty) {
      throw ArgumentError('Range ghalat hai, masalan 1-3,5 likhen');
    }
    final List<int> chunk;
    if (part.contains('-')) {
      final bits = part.split('-');
      final start = int.tryParse(bits[0]);
      final end = bits.length == 2 ? int.tryParse(bits[1]) : null;
      if (start == null || end == null) {
        throw ArgumentError('Range ghalat hai: $part');
      }
      if (start > end) {
        throw ArgumentError('Range ulta hai: $part (chhota number pehle)');
      }
      chunk = [for (var p = start; p <= end; p++) p];
    } else {
      final p = int.tryParse(part);
      if (p == null) throw ArgumentError('Page number ghalat hai: $part');
      chunk = [p];
    }
    for (final p in chunk) {
      if (p < 1 || p > totalPages) {
        throw ArgumentError(
          'Page $p nahi hai, PDF mein kul $totalPages pages hain',
        );
      }
      if (seen.add(p - 1)) pages.add(p - 1);
    }
  }
  return pages;
}

PdfPlan mergePlan(List<int> pageCounts, {bool isAdmin = false}) {
  if (pageCounts.length < 2) {
    throw ArgumentError('Merge ke liye kam az kam 2 PDF chahiye');
  }
  if (pageCounts.any((c) => c < 1)) {
    throw ArgumentError('Ek PDF khaali hai (0 pages)');
  }
  final pages = <PageRef>[
    for (var s = 0; s < pageCounts.length; s++)
      for (var p = 0; p < pageCounts[s]; p++) PageRef(s, p),
  ];
  return PdfPlan('merge', [pages], coinCost('merge', isAdmin: isAdmin));
}

/// every: har N pages ki alag file. ranges: '1-3;5-6' har hissa alag file.
/// Dono null hon to har page alag file.
PdfPlan splitPlan(
  int totalPages, {
  int? every,
  String? ranges,
  bool isAdmin = false,
}) {
  if (totalPages < 1) throw ArgumentError('PDF mein koi page nahi hai');
  if (every != null && ranges != null) {
    throw ArgumentError('Ya every chunen ya ranges, dono nahi');
  }
  final outputs = <List<PageRef>>[];
  if (ranges != null) {
    for (final chunk in ranges.split(';')) {
      outputs.add([
        for (final p in parsePageRange(chunk, totalPages)) PageRef(0, p),
      ]);
    }
  } else {
    final step = every ?? 1;
    if (step < 1) throw ArgumentError('Har file mein kam az kam 1 page ho');
    for (var start = 0; start < totalPages; start += step) {
      final end = start + step > totalPages ? totalPages : start + step;
      outputs.add([for (var p = start; p < end; p++) PageRef(0, p)]);
    }
  }
  if (outputs.length < 2 && every == null && ranges == null) {
    throw ArgumentError('Ek page ki PDF split nahi hoti');
  }
  return PdfPlan('split', outputs, coinCost('split', isAdmin: isAdmin));
}

PdfPlan extractPlan(int totalPages, String rangeText, {bool isAdmin = false}) =>
    PdfPlan('extract', [
      [for (final p in parsePageRange(rangeText, totalPages)) PageRef(0, p)],
    ], coinCost('extract', isAdmin: isAdmin));

PdfPlan deletePlan(int totalPages, String rangeText, {bool isAdmin = false}) {
  final drop = parsePageRange(rangeText, totalPages).toSet();
  final keep = [
    for (var p = 0; p < totalPages; p++)
      if (!drop.contains(p)) PageRef(0, p),
  ];
  if (keep.isEmpty) {
    throw ArgumentError(
      'Saare pages delete nahi ho sakte, kam az kam 1 rakhen',
    );
  }
  return PdfPlan('delete_pages', [
    keep,
  ], coinCost('delete_pages', isAdmin: isAdmin));
}

PdfPlan rotatePlan(
  int totalPages,
  String? rangeText,
  int degrees, {
  bool isAdmin = false,
}) {
  if (degrees % 90 != 0) {
    throw ArgumentError('Rotation sirf 90, 180 ya 270 ho sakta hai');
  }
  final deg = degrees % 360;
  if (deg == 0) throw ArgumentError('Rotation 0 hai, kuch badlega nahi');
  final targets = rangeText == null
      ? {for (var p = 0; p < totalPages; p++) p}
      : parsePageRange(rangeText, totalPages).toSet();
  return PdfPlan('rotate', [
    [
      for (var p = 0; p < totalPages; p++)
        PageRef(0, p, targets.contains(p) ? deg : 0),
    ],
  ], coinCost('rotate', isAdmin: isAdmin));
}

/// newOrder 1-based user order, har page bilkul ek dafa.
PdfPlan reorderPlan(
  int totalPages,
  List<int> newOrder, {
  bool isAdmin = false,
}) {
  final sorted = [...newOrder]..sort();
  final expected = [for (var p = 1; p <= totalPages; p++) p];
  if (sorted.length != expected.length ||
      !List.generate(
        sorted.length,
        (i) => sorted[i] == expected[i],
      ).every((e) => e)) {
    throw ArgumentError('Har page bilkul ek dafa ana chahiye');
  }
  return PdfPlan('reorder', [
    [for (final p in newOrder) PageRef(0, p - 1)],
  ], coinCost('reorder', isAdmin: isAdmin));
}

/// A4 points (72 dpi): 595 x 842. Image fit + center, chaudi image par
/// page khud landscape. Return: [pageW, pageH, imgX, imgY, imgW, imgH].
List<double> imagePageLayout(int imgWPx, int imgHPx, {double marginPt = 36}) {
  if (imgWPx < 1 || imgHPx < 1) throw ArgumentError('Image size ghalat hai');
  var pw = 595.0, ph = 842.0;
  if (imgWPx > imgHPx) {
    final t = pw;
    pw = ph;
    ph = t;
  }
  final availW = pw - 2 * marginPt, availH = ph - 2 * marginPt;
  if (availW <= 0 || availH <= 0) throw ArgumentError('Margin boht zyada hai');
  final scaleW = availW / imgWPx, scaleH = availH / imgHPx;
  final scale = scaleW < scaleH ? scaleW : scaleH;
  final w = imgWPx * scale, h = imgHPx * scale;
  return [pw, ph, (pw - w) / 2, (ph - h) / 2, w, h];
}

/// Render size pixels mein. 150 dpi mobile balance, 300 par memory 4 guna.
List<int> pdfToImageSize(double pageWPt, double pageHPt, {int dpi = 150}) {
  if (![72, 100, 150, 200, 300].contains(dpi)) {
    throw ArgumentError('DPI sirf 72/100/150/200/300 ho sakta hai');
  }
  return [(pageWPt * dpi / 72).round(), (pageHPt * dpi / 72).round()];
}

/// preset -> [imageDpiCap, jpegQuality]
const Map<String, List<int>> compressPresets = {
  'halka': [200, 85],
  'normal': [150, 75],
  'zyada': [100, 60],
};

String outputName(String base, String tool, {int index = 1, int total = 1}) {
  final name = base.contains('.')
      ? base.substring(0, base.lastIndexOf('.'))
      : base;
  var safe = name
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (safe.isEmpty) safe = 'document';
  final suffix = total > 1 ? '-$index' : '';
  return '$safe-${tool.replaceAll('_', '-')}$suffix.pdf';
}
