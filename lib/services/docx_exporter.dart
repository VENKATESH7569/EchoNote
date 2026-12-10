import 'dart:convert';
import 'dart:io';
import 'guide_manuscript.dart';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../models/meeting_models.dart';

class DocxExporter {
  static final RegExp _xmlCtrlRe = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]');

  static const String _contentTypesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Default Extension="png" ContentType="image/png"/>
  <Default Extension="jpg" ContentType="image/jpeg"/>
  <Default Extension="jpeg" ContentType="image/jpeg"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
  <Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/>
  <Override PartName="/word/header1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.header+xml"/>
  <Override PartName="/word/footer1.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml"/>
</Types>
''';

  static const String _rootRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>
''';

  static const String _settingsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:updateFields w:val="true"/>
</w:settings>
''';

  static const String _stylesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:rPr>
      <w:rFonts w:ascii="Calibri" w:hAnsi="Calibri"/>
      <w:sz w:val="22"/>
      <w:color w:val="1E293B"/>
    </w:rPr>
    <w:pPr><w:spacing w:after="110" w:line="276" w:lineRule="auto"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Title">
    <w:name w:val="Title"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="48"/><w:color w:val="1E1B4B"/></w:rPr>
    <w:pPr><w:spacing w:before="120" w:after="160"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Subtitle">
    <w:name w:val="Subtitle"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="26"/><w:color w:val="4F46E5"/></w:rPr>
    <w:pPr><w:spacing w:before="40" w:after="200"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading1">
    <w:name w:val="heading 1"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="32"/><w:color w:val="312E81"/></w:rPr>
    <w:pPr><w:keepNext/><w:spacing w:before="280" w:after="120"/><w:pBdr><w:bottom w:val="single" w:sz="8" w:space="4" w:color="C7D2FE"/></w:pBdr></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading2">
    <w:name w:val="heading 2"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="26"/><w:color w:val="0F766E"/></w:rPr>
    <w:pPr><w:keepNext/><w:spacing w:before="220" w:after="90"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading3">
    <w:name w:val="heading 3"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="22"/><w:color w:val="334155"/></w:rPr>
    <w:pPr><w:keepNext/><w:spacing w:before="140" w:after="60"/></w:pPr>
  </w:style>
</w:styles>
''';

  static String _esc(String v) => v
      .replaceAll(_xmlCtrlRe, '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static (int, int) _readImageSize(Uint8List data) {
    if (data.length >= 24 &&
        data[0] == 0x89 &&
        data[1] == 0x50 &&
        data[2] == 0x4E &&
        data[3] == 0x47) {
      final bd = ByteData.sublistView(data, 16, 24);
      final w = bd.getUint32(0);
      final h = bd.getUint32(4);
      if (w > 0 && h > 0) return (w, h);
    }
    if (data.length >= 4 && data[0] == 0xFF && data[1] == 0xD8) {
      var idx = 2;
      while (idx + 9 < data.length) {
        if (data[idx] != 0xFF) {
          idx++;
          continue;
        }
        final marker = data[idx + 1];
        if (marker == 0xD8 ||
            marker == 0xD9 ||
            marker == 0x00 ||
            marker == 0x01 ||
            (marker >= 0xD0 && marker <= 0xD7)) {
          idx += 2;
          continue;
        }
        final segLen = (data[idx + 2] << 8) | data[idx + 3];
        if ((marker >= 0xC0 && marker <= 0xC3) && idx + 8 < data.length) {
          final h = (data[idx + 5] << 8) | data[idx + 6];
          final w = (data[idx + 7] << 8) | data[idx + 8];
          if (w > 0 && h > 0) return (w, h);
        }
        if (segLen < 2) break;
        idx += 2 + segLen;
      }
    }
    return (1200, 680);
  }

  static String _pText(
    String text, {
    String? style,
    String boldPrefix = '',
    String fill = '',
    String borderColor = '',
    bool italic = false,
    bool mono = false,
    bool center = false,
    String color = '',
  }) {
    final styleXml = style != null ? '<w:pStyle w:val="$style"/>' : '';
    final jcXml = center ? '<w:jc w:val="center"/>' : '';
    final shdXml = fill.isNotEmpty
        ? '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>'
        : '';
    final bdrXml = borderColor.isNotEmpty
        ? '<w:pBdr><w:left w:val="single" w:sz="18" w:space="8" w:color="$borderColor"/></w:pBdr>'
        : '';
    final indXml = (fill.isNotEmpty || borderColor.isNotEmpty)
        ? '<w:ind w:left="140" w:right="140"/>'
        : '';
    final ppr = (styleXml.isNotEmpty ||
            jcXml.isNotEmpty ||
            shdXml.isNotEmpty ||
            bdrXml.isNotEmpty ||
            indXml.isNotEmpty)
        ? '<w:pPr>$styleXml$jcXml$shdXml$bdrXml$indXml</w:pPr>'
        : '';

    final runs = StringBuffer();
    if (boldPrefix.isNotEmpty) {
      runs.write(
        '<w:r><w:rPr><w:b/><w:color w:val="0F172A"/></w:rPr>'
        '<w:t xml:space="preserve">${_esc(boldPrefix)}</w:t></w:r>',
      );
    }

    final rprParts = StringBuffer();
    if (mono) {
      rprParts.write('<w:rFonts w:ascii="Consolas" w:hAnsi="Consolas"/><w:sz w:val="19"/>');
    }
    if (italic) {
      rprParts.write('<w:i/>');
    }
    if (color.isNotEmpty) {
      rprParts.write('<w:color w:val="$color"/>');
    } else if (italic) {
      rprParts.write('<w:color w:val="475569"/>');
    }
    final rpr = rprParts.isNotEmpty ? '<w:rPr>${rprParts.toString()}</w:rPr>' : '';

    final lines = text.isEmpty ? const [''] : text.split('\n');
    for (var li = 0; li < lines.length; li++) {
      if (li > 0) runs.write('<w:r><w:br/></w:r>');
      runs.write('<w:r>$rpr<w:t xml:space="preserve">${_esc(lines[li])}</w:t></w:r>');
    }
    return '<w:p>$ppr${runs.toString()}</w:p>';
  }

  static String _tblXml(
    List<String> headers,
    List<List<String>> rows, {
    List<int>? colWidthsDxa,
    String headerFill = '312E81',
  }) {
    final nCols = math.max(
      1,
      headers.isNotEmpty ? headers.length : (rows.isNotEmpty ? rows.first.length : 1),
    );
    const totalW = 9720;
    final widths = (colWidthsDxa != null && colWidthsDxa.length == nCols)
        ? colWidthsDxa
        : List<int>.filled(nCols, totalW ~/ nCols);

    final grid = widths.map((cw) => '<w:gridCol w:w="$cw"/>').join();
    final sumW = widths.fold<int>(0, (a, b) => a + b);
    final tblPr = '<w:tblPr>'
        '<w:tblW w:w="$sumW" w:type="dxa"/>'
        '<w:tblBorders>'
        '<w:top w:val="single" w:sz="6" w:space="0" w:color="CBD5E1"/>'
        '<w:left w:val="single" w:sz="6" w:space="0" w:color="CBD5E1"/>'
        '<w:bottom w:val="single" w:sz="8" w:space="0" w:color="94A3B8"/>'
        '<w:right w:val="single" w:sz="6" w:space="0" w:color="CBD5E1"/>'
        '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="E2E8F0"/>'
        '<w:insideV w:val="single" w:sz="4" w:space="0" w:color="E2E8F0"/>'
        '</w:tblBorders>'
        '<w:tblCellMar><w:top w:w="80" w:type="dxa"/><w:left w:w="120" w:type="dxa"/><w:bottom w:w="80" w:type="dxa"/><w:right w:w="120" w:type="dxa"/></w:tblCellMar>'
        '</w:tblPr>';

    final trParts = StringBuffer();
    if (headers.isNotEmpty) {
      final cells = StringBuffer();
      for (var ci = 0; ci < nCols; ci++) {
        final val = ci < headers.length ? headers[ci] : '';
        cells.write(
          '<w:tc><w:tcPr><w:tcW w:w="${widths[ci]}" w:type="dxa"/><w:shd w:val="clear" w:color="auto" w:fill="$headerFill"/></w:tcPr>'
          '<w:p><w:pPr><w:spacing w:after="40"/></w:pPr><w:r><w:rPr><w:b/><w:sz w:val="20"/><w:color w:val="FFFFFF"/></w:rPr>'
          '<w:t xml:space="preserve">${_esc(val)}</w:t></w:r></w:p></w:tc>',
        );
      }
      trParts.write('<w:tr><w:trPr><w:tblHeader/></w:trPr>${cells.toString()}</w:tr>');
    }

    for (var ri = 0; ri < rows.length; ri++) {
      final row = rows[ri];
      final bg = ri.isOdd ? 'F8FAFC' : 'FFFFFF';
      final cells = StringBuffer();
      for (var ci = 0; ci < nCols; ci++) {
        final val = ci < row.length ? row[ci] : '';
        cells.write(
          '<w:tc><w:tcPr><w:tcW w:w="${widths[ci]}" w:type="dxa"/><w:shd w:val="clear" w:color="auto" w:fill="$bg"/></w:tcPr>'
          '<w:p><w:pPr><w:spacing w:after="40"/></w:pPr><w:r><w:rPr><w:sz w:val="20"/><w:color w:val="1E293B"/></w:rPr>'
          '<w:t xml:space="preserve">${_esc(val)}</w:t></w:r></w:p></w:tc>',
        );
      }
      trParts.write('<w:tr><w:trPr><w:cantSplit/></w:trPr>${cells.toString()}</w:tr>');
    }

    return '<w:tbl>$tblPr<w:tblGrid>$grid</w:tblGrid>${trParts.toString()}</w:tbl>';
  }

  static String _pImage(
    String rid,
    int docPrId,
    String name,
    int widthPx,
    int heightPx,
  ) {
    const cx = 5670000;
    final cy = ((cx * heightPx) / math.max(1, widthPx))
        .round()
        .clamp(1200000, 6800000);
    final escName = _esc(name);
    return '<w:p><w:pPr><w:jc w:val="center"/><w:spacing w:before="100" w:after="80"/></w:pPr>'
        '<w:r><w:drawing>'
        '<wp:inline distT="0" distB="0" distL="0" distR="0" '
        'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">'
        '<wp:extent cx="$cx" cy="$cy"/>'
        '<wp:effectExtent l="0" t="0" r="0" b="0"/>'
        '<wp:docPr id="$docPrId" name="$escName"/>'
        '<wp:cNvGraphicFramePr><a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/></wp:cNvGraphicFramePr>'
        '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
        '<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">'
        '<pic:nvPicPr><pic:cNvPr id="$docPrId" name="$escName"/><pic:cNvPicPr/></pic:nvPicPr>'
        '<pic:blipFill>'
        '<a:blip r:embed="$rid" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"/>'
        '<a:stretch><a:fillRect/></a:stretch>'
        '</pic:blipFill>'
        '<pic:spPr>'
        '<a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
        '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'
        '</pic:spPr>'
        '</pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>';
  }

  static String _headerXml(String cleanTitle) {
    final trimmed = cleanTitle.length > 56 ? cleanTitle.substring(0, 56) : cleanTitle;
    return '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:hdr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:p><w:pPr><w:jc w:val="right"/></w:pPr>'
        '<w:r><w:rPr><w:i/><w:sz w:val="18"/><w:color w:val="64748B"/></w:rPr>'
        '<w:t xml:space="preserve">EchoNote Learning Guide  |  ${_esc(trimmed)}</w:t></w:r>'
        '</w:p></w:hdr>';
  }

  static String _footerXml() =>
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:ftr xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:p><w:pPr><w:jc w:val="center"/></w:pPr>'
      '<w:r><w:rPr><w:sz w:val="18"/><w:color w:val="64748B"/></w:rPr>'
      '<w:t xml:space="preserve">Generated by EchoNote  •  Page </w:t></w:r>'
      '<w:r><w:fldChar w:fldCharType="begin"/></w:r>'
      '<w:r><w:instrText xml:space="preserve"> PAGE </w:instrText></w:r>'
      '<w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>'
      '<w:r><w:rPr><w:sz w:val="18"/><w:color w:val="64748B"/></w:rPr><w:t xml:space="preserve"> of </w:t></w:r>'
      '<w:r><w:fldChar w:fldCharType="begin"/></w:r>'
      '<w:r><w:instrText xml:space="preserve"> NUMPAGES </w:instrText></w:r>'
      '<w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>1</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r>'
      '</w:p></w:ftr>';

  static Future<File> writeExplanationDocx({
    required File outFile,
    required String title,
    required String overview,
    required MeetingAnalysisResult analysis,
    required List<({File file, String caption})> topicImages,
    List<GuideBlock>? manuscript,
    DocGenOptions? options,
    void Function(String)? onProgress,
  }) async {
    if (onProgress != null) {
      try {
        onProgress('Formatting DOCX...');
      } catch (_) {}
    }

    final opts = (options ??
            DocGenOptions(
              style: analysis.docStyle,
              depth: analysis.explanationDepth,
            ))
        .withPresetDefaults();

    // Reserve rId1=styles, rId2=header1, rId3=footer1, rId4=settings
    final mediaEntries = <({String rid, String target, Uint8List bytes})>[];
    final bodyParts = StringBuffer();
    var nextRid = 5;
    var nextPicId = 1;

    Future<void> embedImage(File imgFile, String caption) async {
      if (!opts.includeDiagrams) return;
      if (!await imgFile.exists()) return;
      final dotIdx = imgFile.path.lastIndexOf('.');
      final ext =
          dotIdx >= 0 ? imgFile.path.substring(dotIdx + 1).toLowerCase() : '';
      if (ext != 'png' && ext != 'jpg' && ext != 'jpeg') return;
      final raw = await imgFile.readAsBytes();
      if (raw.length < 256) return;
      final isPng = raw.length >= 8 &&
          raw[0] == 0x89 &&
          raw[1] == 0x50 &&
          raw[2] == 0x4E &&
          raw[3] == 0x47;
      final isJpg = raw.length >= 2 && raw[0] == 0xFF && raw[1] == 0xD8;
      if (!isPng && !isJpg) return;

      final rid = 'rId${nextRid++}';
      final target = 'media/img_${mediaEntries.length + 1}.$ext';
      mediaEntries.add((rid: rid, target: target, bytes: raw));
      final (w, h) = _readImageSize(raw);
      bodyParts.write(_pImage(rid, nextPicId++, imgFile.uri.pathSegments.last, w, h));
      if (caption.isNotEmpty) {
        bodyParts.write(_pText(caption, italic: true, center: true));
      }
    }

    final cleanTitle =
        title.trim().isEmpty ? 'Visual Concept Learning Guide' : title.trim();
    final blocks = manuscript ?? await buildManuscript(title, overview, analysis, opts, topicImages);
    for (final b in blocks) {
      switch (b.kind) {
        case 'h1': case 'h2': case 'h3':
          bodyParts.write(_pText(b.text, style: 'Heading${b.kind[1]}'));
        case 'code': bodyParts.write(_pText(b.text, mono: true, fill: 'F1F5F9'));
        case 'table': bodyParts.write(_tblXml(b.rows.first, b.rows.skip(1).toList()));
        case 'image': await embedImage(File(b.text), '');
        default: bodyParts.write(_pText(b.text));
      }
    }
    final documentXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<w:body>'
        '${bodyParts.toString()}'
        '<w:sectPr>'
        '<w:headerReference w:type="default" r:id="rId2"/>'
        '<w:footerReference w:type="default" r:id="rId3"/>'
        '<w:pgSz w:w="12240" w:h="15840"/>'
        '<w:pgMar w:top="1080" w:right="1080" w:bottom="1080" w:left="1080" w:header="540" w:footer="540"/>'
        '</w:sectPr>'
        '</w:body></w:document>';

    final relsParts = StringBuffer()
      ..write(
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>',
      )
      ..write(
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/header" Target="header1.xml"/>',
      )
      ..write(
        '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/footer" Target="footer1.xml"/>',
      )
      ..write(
        '<Relationship Id="rId4" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/>',
      );
    for (final m in mediaEntries) {
      relsParts.write(
        '<Relationship Id="${m.rid}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="${m.target}"/>',
      );
    }
    final docRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '${relsParts.toString()}'
        '</Relationships>';

    final archive = Archive();
    void addText(String path, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(path, bytes.length, bytes));
    }

    addText('[Content_Types].xml', _contentTypesXml);
    addText('_rels/.rels', _rootRelsXml);
    addText('word/styles.xml', _stylesXml);
    addText('word/settings.xml', _settingsXml);
    addText('word/header1.xml', _headerXml(cleanTitle));
    addText('word/footer1.xml', _footerXml());
    addText('word/_rels/document.xml.rels', docRelsXml);
    addText('word/document.xml', documentXml);
    for (final m in mediaEntries) {
      archive.addFile(ArchiveFile('word/${m.target}', m.bytes.length, m.bytes));
    }

    if (!await outFile.parent.exists()) {
      await outFile.parent.create(recursive: true);
    }
    final encoded = ZipEncoder().encode(archive);
    final decoded = ZipDecoder().decodeBytes(encoded, verify: true);
    final documentPart = decoded.findFile('word/document.xml');
    if (documentPart == null) throw StateError('Missing Word document body.');
    final body = utf8.decode(documentPart.content as List<int>);
    for (final b in blocks.where((b) => b.kind == 'h2')) {
      if (!body.contains(_pText(b.text, style: 'Heading2'))) {
        throw StateError('Missing heading in Word export: ${b.text}');
      }
    }
    for (final entry in mediaEntries) {
      if (decoded.findFile('word/${entry.target}') == null) {
        throw StateError('Missing illustration in Word export.');
      }
    }
    final temporary = await outFile.parent.createTemp('echonote-docx-');
    try {
      final staged = File('${temporary.path}${Platform.pathSeparator}guide.docx');
      await staged.writeAsBytes(encoded, flush: true);
      await staged.rename(outFile.path);
    } finally {
      await temporary.delete(recursive: true);
    }
    return outFile;
  }
}
