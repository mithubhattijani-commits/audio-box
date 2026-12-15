import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';
import 'package:share_plus/share_plus.dart';

import '../services/coins_service.dart';
import '../services/pdf_tools_plan.dart';
import '../services/silence_cut_ffmpeg_kit_adapter.dart';
import '../widgets/tool_dashboard_header.dart';

/// PDF Tools Phase 1 (v1.0.27): Image-to-PDF + PDF-to-Image.
///
/// Dependency note (parent wiring): pubspec mein `pdf`/`printing`
/// NAHI hain, `file_picker` hai. Image-to-PDF bina nayi dependency
/// ke hai — maujooda ffmpeg har image ko JPEG banata hai aur neeche
/// wala chhota PDF writer (DCTDecode) usay A4 page par lagata hai.
/// PDF-to-Image ke liye sirf ek halki dependency lazmi hai:
/// `pdfx` (Android ka built-in PdfRenderer / iOS PDFKit use karta
/// hai, koi bhari native library bundle nahi — APK size par asar
/// na honay ke barabar, asal build par napna hoga). Parent ko
/// pubspec mein `pdfx: ^2.9.2` add karke home se ye screen wire
/// karni hai; is file ke ilawa kuch nahi chahiye.
///
/// Coins (pdf_tools_plan.dart): Image-to-PDF 10 + 1/image (max 30),
/// PDF-to-Image 10 + 1/page (max 40). Admin unlimited (0), fail ya
/// zero output par poora refund — baqi tools wala rule.
class PdfToolsScreen extends StatefulWidget {
  final CoinsService coins;
  final Locale locale;
  const PdfToolsScreen({
    super.key,
    required this.coins,
    this.locale = const Locale('en'),
  });

  @override
  State<PdfToolsScreen> createState() => _PdfToolsScreenState();
}

class _PdfToolsScreenState extends State<PdfToolsScreen> {
  static const int _maxImages = 30;
  static const int _maxPages = 100;

  int _tab = 0; // 0 = Image to PDF, 1 = PDF to Image
  bool _busy = false;
  double _progress = 0;
  String _status = '';

  // Image-to-PDF state.
  final List<File> _images = [];
  final List<String> _imageNames = [];

  // PDF-to-Image state.
  File? _pdf;
  String _pdfName = '';
  int _pdfPages = 0;
  int _dpi = 150;
  final TextEditingController _rangeCtrl = TextEditingController();

  // Results (line-by-line boxes, tap = preview).
  final List<File> _results = [];
  bool _resultIsPdf = false;

  @override
  void dispose() {
    _rangeCtrl.dispose();
    super.dispose();
  }

  bool get _admin => widget.coins.isAdmin;

  int get _imageCost => _images.isEmpty
      ? 0
      : coinCost('image_to_pdf', units: _images.length, isAdmin: _admin);

  /// Range text se selected pages (0-based); khaali = saare pages.
  /// Ghalat range par null (error _status mein dikhta hai).
  List<int>? get _selectedPages {
    if (_pdfPages < 1) return null;
    final text = _rangeCtrl.text.trim();
    if (text.isEmpty) {
      return [for (var p = 0; p < _pdfPages; p++) p];
    }
    try {
      return parsePageRange(text, _pdfPages);
    } on ArgumentError {
      return null;
    }
  }

  int get _pdfCost {
    final pages = _selectedPages;
    if (pages == null || pages.isEmpty) return 0;
    return coinCost('pdf_to_image', units: pages.length, isAdmin: _admin);
  }

  void _say(String s) {
    if (mounted) setState(() => _status = s);
  }

  void _progressTo(double p, String stage) {
    if (mounted) {
      setState(() {
        _progress = p.clamp(0, 100);
        _status = stage;
      });
    }
  }

  // ---------------------------------------------------------------- pick

  Future<void> _pickImages() async {
    if (_busy) return;
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    var skipped = 0;
    setState(() {
      for (final f in picked) {
        if (f.path == null) continue;
        if (_images.length >= _maxImages) {
          skipped++;
          continue;
        }
        _images.add(File(f.path!));
        _imageNames.add(f.name);
      }
      _results.clear();
      _status = skipped > 0
          ? 'Ek dafa mein zyada se zyada $_maxImages images — '
                '$skipped chhor di gayin.'
          : '${_images.length} image(s) tayyar hain. Order upar/'
                'neeche se theek karke PDF banayen.';
    });
  }

  Future<void> _pickPdf() async {
    if (_busy) return;
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
    );
    if (picked?.path == null || !mounted) return;
    final file = File(picked!.path!);
    setState(() {
      _busy = true;
      _status = 'PDF parh raha hai…';
    });
    try {
      final doc = await PdfDocument.openFile(file.path);
      final pages = doc.pagesCount;
      await doc.close();
      if (!mounted) return;
      setState(() {
        _pdf = file;
        _pdfName = picked.name;
        _pdfPages = pages;
        _results.clear();
        _status = pages > _maxPages
            ? 'Is PDF mein $pages pages hain — ek dafa mein '
                  '$_maxPages pages tak convert honge, range likh '
                  'kar hisa chunen (masalan 1-$_maxPages).'
            : 'PDF tayyar hai: $pages page(s). Quality chunen aur '
                  'images banayen.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _pdf = null;
        _pdfPages = 0;
        _status =
            'Ye PDF nahi khuli — password wali ya kharab file ho '
            'sakti hai. Doosri PDF chunen, coins nahi kate.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------- coins

  /// Kaam se pehle coins kato. Admin par cost 0 hai (unlimited).
  /// False = coins kam, kaam shuru hi nahi hoga.
  Future<bool> _charge(int cost, String reason) async {
    if (cost <= 0) return true;
    if (!widget.coins.canAfford(cost)) {
      _say(
        'Coins kam hain ($cost chahiye) — Coins tab se ads dekh '
        'kar coins le len.',
      );
      return false;
    }
    return widget.coins.spend(cost, reason: reason);
  }

  Future<void> _refund(int cost, String reason) async {
    if (cost <= 0 || _admin) return; // admin se kata hi nahi tha
    await widget.coins.add(cost, reason: reason);
  }

  // ------------------------------------------------------- image to PDF

  Future<void> _makePdf() async {
    if (_busy || _images.isEmpty) return;
    final cost = _imageCost;
    if (!await _charge(cost, 'pdf_image_to_pdf')) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _results.clear();
    });
    var ok = false;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/pdf_tools');
      await dir.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final runner = FfmpegKitRunner();
      final pages = <_JpegPage>[];
      for (var i = 0; i < _images.length; i++) {
        _progressTo(
          i / _images.length * 90,
          'Image ${i + 1}/${_images.length} tayyar ho rahi hai…',
        );
        // Har image -> saaf JPEG (max 2480px, auto-rotate), taake
        // PNG/WebP/HEIC sab ek jaisi PDF mein lag saken.
        final jpg = File('${dir.path}/tmp_${stamp}_$i.jpg');
        final r = await runner.run([
          '-y',
          '-i',
          _images[i].path,
          '-vf',
          "scale='min(2480,iw)':'min(2480,ih)':"
              'force_original_aspect_ratio=decrease',
          '-frames:v',
          '1',
          '-q:v',
          '3',
          jpg.path,
        ]);
        if (!r.isSuccess || !await jpg.exists()) {
          throw const _PdfToolsException(
            'Ek image nahi parhi ja saki — woh hata kar dobara '
            'try karen.',
          );
        }
        final bytes = await jpg.readAsBytes();
        final info = _jpegInfo(bytes);
        if (info == null) {
          throw const _PdfToolsException(
            'Ek image ka size nahi parha gaya — woh hata kar '
            'dobara try karen.',
          );
        }
        pages.add(_JpegPage(bytes, info.$1, info.$2, info.$3));
        await jpg.delete().catchError((_) => jpg);
      }
      _progressTo(95, 'PDF ban rahi hai…');
      final name = outputName(_imageNames.first, 'image_to_pdf');
      final out = File('${dir.path}/${stamp}_$name');
      await out.writeAsBytes(_buildPdf(pages), flush: true);
      if (!mounted) return;
      ok = true;
      setState(() {
        _results
          ..clear()
          ..add(out);
        _resultIsPdf = true;
        _progress = 100;
        _status =
            'Ho gaya! ${pages.length} page(s) ki PDF tayyar hai. '
            'Download se save karen ya Share karen.';
      });
    } on _PdfToolsException catch (e) {
      _say('${e.message} Coins wapas mil gaye hain.');
    } catch (_) {
      _say(
        'PDF nahi ban saki — coins wapas mil gaye hain. '
        'Dobara try karen.',
      );
    } finally {
      if (shouldRefund(succeeded: ok, outputCount: ok ? 1 : 0)) {
        await _refund(cost, 'pdf_image_to_pdf_refund');
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------- PDF to image

  Future<void> _makeImages() async {
    final pdf = _pdf;
    if (_busy || pdf == null) return;
    final pages = _selectedPages;
    if (pages == null || pages.isEmpty) {
      _say(
        'Page range ghalat hai — masalan 1-3,5 likhen, ya khaali '
        'chhoren saare pages ke liye.',
      );
      return;
    }
    if (pages.length > _maxPages) {
      _say(
        'Ek dafa mein zyada se zyada $_maxPages pages — range '
        'chhota karen.',
      );
      return;
    }
    final cost = _pdfCost;
    if (!await _charge(cost, 'pdf_to_image')) return;
    setState(() {
      _busy = true;
      _progress = 0;
      _results.clear();
    });
    final made = <File>[];
    PdfDocument? doc;
    try {
      final docs = await getApplicationDocumentsDirectory();
      final dir = Directory('${docs.path}/pdf_tools');
      await dir.create(recursive: true);
      final stamp = DateTime.now().millisecondsSinceEpoch;
      doc = await PdfDocument.openFile(pdf.path);
      for (var i = 0; i < pages.length; i++) {
        _progressTo(
          i / pages.length * 100,
          'Page ${pages[i] + 1} ki image ban rahi hai '
          '(${i + 1}/${pages.length})…',
        );
        final page = await doc.getPage(pages[i] + 1);
        try {
          // page.width/height points mein hain; DPI se pixel size.
          final size = pdfToImageSize(
            page.width.toDouble(),
            page.height.toDouble(),
            dpi: _dpi,
          );
          final img = await page.render(
            width: size[0].clamp(1, 3500).toDouble(),
            height: size[1].clamp(1, 3500).toDouble(),
            format: PdfPageImageFormat.jpeg,
            backgroundColor: '#FFFFFF',
          );
          if (img == null || img.bytes.isEmpty) continue;
          final base = outputName(
            _pdfName,
            'pdf_to_image',
            index: pages[i] + 1,
            total: _pdfPages,
          ).replaceAll('.pdf', '.jpg');
          final out = File('${dir.path}/${stamp}_$base');
          await out.writeAsBytes(img.bytes, flush: true);
          made.add(out);
        } finally {
          await page.close();
        }
      }
      if (!mounted) return;
      setState(() {
        _results
          ..clear()
          ..addAll(made);
        _resultIsPdf = false;
        _progress = 100;
        _status = made.isEmpty
            ? 'Koi image nahi bani — coins wapas mil gaye hain. '
                  'Doosri PDF try karen.'
            : 'Ho gaya! ${made.length} image(s) tayyar hain. '
                  'Tap karke dekhen, Download se save karen.';
      });
    } catch (_) {
      _say(
        'Images nahi ban sakin — coins wapas mil gaye hain. '
        'Password wali PDF ho to pehle password hatayen.',
      );
    } finally {
      await doc?.close();
      if (shouldRefund(succeeded: made.isNotEmpty, outputCount: made.length)) {
        await _refund(cost, 'pdf_to_image_refund');
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  // --------------------------------------------------------- save/share

  /// Downloads folder (app ke external Download, baqi tools jaisa
  /// rasta) mein copy. Gallery ke liye native saveImage channel
  /// parent ko MainActivity mein add karna hoga — abhi maujooda
  /// gallery channel sirf video (Movies) save karta hai.
  Future<void> _download(File file) async {
    try {
      final ext = await getExternalStorageDirectory();
      final downloads = Directory('${ext?.path}/Download');
      await downloads.create(recursive: true);
      final name = file.uri.pathSegments.last;
      final target = File('${downloads.path}/$name');
      await file.copy(target.path);
      _say('Download ho gayi: $name (Download folder mein hai).');
    } catch (_) {
      _say('Download nahi ho saki — Share se save kar len.');
    }
  }

  Future<void> _downloadAll() async {
    for (final f in _results) {
      await _download(f);
    }
    if (_results.length > 1) {
      _say(
        '${_results.length} files Download folder mein save '
        'ho gayin.',
      );
    }
  }

  Future<void> _share(List<File> files) async {
    if (files.isEmpty) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [for (final f in files) XFile(f.path)],
        text: _resultIsPdf ? 'PDF — Magic Box' : 'PDF pages — Magic Box',
      ),
    );
  }

  void _preview(File file) {
    if (_resultIsPdf) {
      _share([file]);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Page image')),
          body: Center(child: InteractiveViewer(child: Image.file(file))),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('PDF Tools')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const ToolDashboardHeader(
            icon: Icons.picture_as_pdf,
            title: 'PDF Tools',
            subtitle:
                'Images se PDF banayen, ya PDF ke pages ko images '
                'mein badlen — sab phone par, internet ke baghair. '
                'Image-to-PDF: 10 + 1/image (max 30). '
                'PDF-to-Image: 10 + 1/page (max 40). '
                'Fail par coins wapas.',
            colors: [Color(0xFFB91C1C), Color(0xFF450A0A)],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.monetization_on, color: Color(0xFFFFB300)),
              const SizedBox(width: 6),
              ValueListenableBuilder<int>(
                valueListenable: widget.coins.balance,
                builder: (_, balance, _) => Text(
                  _admin ? 'Admin — unlimited coins' : '$balance coins',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(
                value: 0,
                icon: Icon(Icons.image),
                label: Text('Image to PDF'),
              ),
              ButtonSegment(
                value: 1,
                icon: Icon(Icons.photo_library),
                label: Text('PDF to Image'),
              ),
            ],
            selected: {_tab},
            onSelectionChanged: _busy
                ? null
                : (s) => setState(() {
                    _tab = s.first;
                    _results.clear();
                    _status = '';
                  }),
          ),
          const SizedBox(height: 16),
          if (_tab == 0) ..._imageToPdfTab() else ..._pdfToImageTab(),
          if (_busy) ...[
            const SizedBox(height: 16),
            Text(
              'Kaam ho raha hai — ${_progress.round()}%',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                minHeight: 12,
                value: _progress <= 0
                    ? null
                    : (_progress / 100).clamp(0.0, 1.0),
              ),
            ),
          ],
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(_status),
          ],
          if (_results.isNotEmpty) ..._resultBoxes(),
        ],
      ),
    );
  }

  List<Widget> _imageToPdfTab() {
    return [
      FilledButton.icon(
        onPressed: _busy ? null : _pickImages,
        icon: const Icon(Icons.add_photo_alternate),
        label: Text(_images.isEmpty ? 'Images chunen' : 'Aur images add karen'),
      ),
      if (_images.isNotEmpty) ...[
        const SizedBox(height: 12),
        for (var i = 0; i < _images.length; i++)
          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: ListTile(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  _images[i],
                  width: 48,
                  height: 48,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Icon(Icons.image, size: 40),
                ),
              ),
              title: Text(
                'Page ${i + 1} — ${_imageNames[i]}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_upward),
                    tooltip: 'Upar',
                    onPressed: _busy || i == 0
                        ? null
                        : () => setState(() {
                            final f = _images.removeAt(i);
                            final n = _imageNames.removeAt(i);
                            _images.insert(i - 1, f);
                            _imageNames.insert(i - 1, n);
                          }),
                  ),
                  IconButton(
                    icon: const Icon(Icons.arrow_downward),
                    tooltip: 'Neeche',
                    onPressed: _busy || i == _images.length - 1
                        ? null
                        : () => setState(() {
                            final f = _images.removeAt(i);
                            final n = _imageNames.removeAt(i);
                            _images.insert(i + 1, f);
                            _imageNames.insert(i + 1, n);
                          }),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'Hatayen',
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _images.removeAt(i);
                            _imageNames.removeAt(i);
                          }),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : _makePdf,
          icon: const Icon(Icons.picture_as_pdf),
          label: Text(
            _admin
                ? 'PDF banayen (admin free)'
                : 'PDF banayen ($_imageCost coins)',
          ),
        ),
      ],
    ];
  }

  List<Widget> _pdfToImageTab() {
    final pages = _selectedPages;
    return [
      FilledButton.icon(
        onPressed: _busy ? null : _pickPdf,
        icon: const Icon(Icons.upload_file),
        label: Text(_pdf == null ? 'PDF chunen' : 'Doosri PDF chunen'),
      ),
      if (_pdf != null) ...[
        const SizedBox(height: 12),
        ListTile(
          leading: const Icon(Icons.picture_as_pdf, size: 36),
          title: Text(_pdfName, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '$_pdfPages page(s)'
            '${pages == null ? '' : ' • ${pages.length} selected'}',
          ),
        ),
        const Text(
          'Image quality (DPI)',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final dpi in [100, 150, 200, 300])
              ChoiceChip(
                label: Text('$dpi${dpi == 150 ? ' (best)' : ''}'),
                selected: _dpi == dpi,
                onSelected: _busy ? null : (_) => setState(() => _dpi = dpi),
              ),
          ],
        ),
        if (_dpi == 300) ...[
          const SizedBox(height: 6),
          const Text(
            '300 DPI par image boht bari hogi aur time bhi zyada '
            'lagega — sirf print ke liye chunen.',
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _rangeCtrl,
          enabled: !_busy,
          keyboardType: TextInputType.text,
          decoration: const InputDecoration(
            labelText: 'Pages (khaali = saare)',
            hintText: 'masalan 1-3,5',
            border: OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy || pages == null ? null : _makeImages,
          icon: const Icon(Icons.photo_library),
          label: Text(
            _admin
                ? 'Images banayen (admin free)'
                : 'Images banayen ($_pdfCost coins)',
          ),
        ),
      ],
    ];
  }

  List<Widget> _resultBoxes() {
    return [
      const SizedBox(height: 16),
      const Text(
        'Result',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
      ),
      const SizedBox(height: 8),
      for (final file in _results)
        Card(
          elevation: 3,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: ListTile(
            onTap: () => _preview(file),
            leading: _resultIsPdf
                ? const Icon(Icons.picture_as_pdf, size: 40)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      file,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                    ),
                  ),
            title: Text(
              file.uri.pathSegments.last,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              _resultIsPdf ? 'Tap = share / kholen' : 'Tap = bari image dekhen',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton.filledTonal(
                  icon: const Icon(Icons.download),
                  tooltip: 'Download folder mein save',
                  onPressed: () => _download(file),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  icon: const Icon(Icons.share),
                  tooltip: 'Share',
                  onPressed: () => _share([file]),
                ),
              ],
            ),
          ),
        ),
      if (_results.length > 1) ...[
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _downloadAll,
                icon: const Icon(Icons.download),
                label: const Text('Sab download karen'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _share(_results),
                icon: const Icon(Icons.share),
                label: const Text('Sab share karen'),
              ),
            ),
          ],
        ),
      ],
    ];
  }
}

class _PdfToolsException implements Exception {
  final String message;
  const _PdfToolsException(this.message);
}

class _JpegPage {
  final Uint8List bytes;
  final int width;
  final int height;
  final int components;
  const _JpegPage(this.bytes, this.width, this.height, this.components);
}

/// JPEG header (SOF0/SOF2) se width, height, components.
/// Ghalat/adhuri file par null.
(int, int, int)? _jpegInfo(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  var i = 2;
  while (i + 9 < b.length) {
    if (b[i] != 0xFF) return null;
    final marker = b[i + 1];
    if (marker == 0xC0 || marker == 0xC2) {
      final h = (b[i + 5] << 8) | b[i + 6];
      final w = (b[i + 7] << 8) | b[i + 8];
      final comp = b[i + 9];
      if (w < 1 || h < 1 || comp < 1 || comp > 4) return null;
      return (w, h, comp);
    }
    // Standalone markers (RSTn, SOI, EOI, TEM) ki length nahi hoti.
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD9)) {
      i += 2;
      continue;
    }
    final len = (b[i + 2] << 8) | b[i + 3];
    if (len < 2) return null;
    i += 2 + len;
  }
  return null;
}

/// Chhota PDF writer: har JPEG A4 page par center-fit (plan ka
/// imagePageLayout), DCTDecode se seedha embed — re-encode nahi,
/// quality waisi ki waisi. Koi package nahi chahiye.
Uint8List _buildPdf(List<_JpegPage> pages) {
  final out = BytesBuilder();
  final offsets = <int>[];
  void write(String s) => out.add(ascii.encode(s));
  void obj(int id, void Function() body) {
    while (offsets.length < id) {
      offsets.add(0);
    }
    offsets[id - 1] = out.length;
    write('$id 0 obj\n');
    body();
    write('\nendobj\n');
  }

  write('%PDF-1.4\n%');
  out.add(const [0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
  // Objects: 1 catalog, 2 pages, phir har page ke 3 (page, content,
  // image).
  final pageIds = [for (var i = 0; i < pages.length; i++) 3 + i * 3];
  obj(1, () => write('<< /Type /Catalog /Pages 2 0 R >>'));
  obj(
    2,
    () => write(
      '<< /Type /Pages /Count ${pages.length} /Kids '
      '[${pageIds.map((id) => '$id 0 R').join(' ')}] >>',
    ),
  );
  String n(double v) => v.toStringAsFixed(2);
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    final layout = imagePageLayout(page.width, page.height);
    final pageId = pageIds[i];
    final contentId = pageId + 1;
    final imageId = pageId + 2;
    obj(
      pageId,
      () => write(
        '<< /Type /Page /Parent 2 0 R '
        '/MediaBox [0 0 ${n(layout[0])} ${n(layout[1])}] '
        '/Resources << /XObject << /Im$i $imageId 0 R >> >> '
        '/Contents $contentId 0 R >>',
      ),
    );
    final content =
        'q ${n(layout[4])} 0 0 ${n(layout[5])} '
        '${n(layout[2])} ${n(layout[3])} cm /Im$i Do Q';
    obj(contentId, () {
      write('<< /Length ${content.length} >>\nstream\n');
      write(content);
      write('\nendstream');
    });
    final colorSpace = switch (page.components) {
      1 => '/DeviceGray',
      4 => '/DeviceCMYK',
      _ => '/DeviceRGB',
    };
    final decode = page.components == 4 ? ' /Decode [1 0 1 0 1 0 1 0]' : '';
    obj(imageId, () {
      write(
        '<< /Type /XObject /Subtype /Image /Width ${page.width} '
        '/Height ${page.height} /ColorSpace $colorSpace '
        '/BitsPerComponent 8 /Filter /DCTDecode$decode '
        '/Length ${page.bytes.length} >>\nstream\n',
      );
      out.add(page.bytes);
      write('\nendstream');
    });
  }
  final xrefAt = out.length;
  final total = 2 + pages.length * 3;
  write('xref\n0 ${total + 1}\n0000000000 65535 f \n');
  for (var id = 1; id <= total; id++) {
    write('${offsets[id - 1].toString().padLeft(10, '0')} 00000 n \n');
  }
  write(
    'trailer\n<< /Size ${total + 1} /Root 1 0 R >>\n'
    'startxref\n$xrefAt\n%%EOF\n',
  );
  return out.toBytes();
}
