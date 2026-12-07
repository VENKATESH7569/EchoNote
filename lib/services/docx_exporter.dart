import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../models/meeting_models.dart';

class DocxExporter {
  static const String _contentTypesXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Default Extension="png" ContentType="image/png"/>
  <Default Extension="jpg" ContentType="image/jpeg"/>
  <Default Extension="jpeg" ContentType="image/jpeg"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
</Types>
''';

  static const String _rootRelsXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>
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
    <w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Title">
    <w:name w:val="Title"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="44"/><w:color w:val="1E1B4B"/></w:rPr>
    <w:pPr><w:spacing w:before="80" w:after="160"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading1">
    <w:name w:val="heading 1"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="32"/><w:color w:val="312E81"/></w:rPr>
    <w:pPr><w:spacing w:before="240" w:after="120"/></w:pPr>
  </w:style>
  <w:style w:type="paragraph" w:styleId="Heading2">
    <w:name w:val="heading 2"/>
    <w:basedOn w:val="Normal"/>
    <w:rPr><w:b/><w:sz w:val="26"/><w:color w:val="0F766E"/></w:rPr>
    <w:pPr><w:spacing w:before="200" w:after="80"/></w:pPr>
  </w:style>
</w:styles>
''';

  static String _esc(String v) => v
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
    bool italic = false,
  }) {
    final styleXml = style != null ? '<w:pStyle w:val="$style"/>' : '';
    final shdXml = fill.isNotEmpty
        ? '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>'
        : '';
    final ppr = (styleXml.isNotEmpty || shdXml.isNotEmpty)
        ? '<w:pPr>$styleXml$shdXml</w:pPr>'
        : '';
    final runs = StringBuffer();
    if (boldPrefix.isNotEmpty) {
      runs.write(
        '<w:r><w:rPr><w:b/><w:color w:val="0F172A"/></w:rPr>'
        '<w:t xml:space="preserve">${_esc(boldPrefix)}</w:t></w:r>',
      );
    }
    final rpr =
        italic ? '<w:rPr><w:i/><w:color w:val="475569"/></w:rPr>' : '';
    runs.write('<w:r>$rpr<w:t xml:space="preserve">${_esc(text)}</w:t></w:r>');
    return '<w:p>$ppr${runs.toString()}</w:p>';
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
    return '<w:p><w:pPr><w:jc w:val="center"/><w:spacing w:before="80" w:after="120"/></w:pPr>'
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

  static Future<File> writeExplanationDocx({
    required File outFile,
    required String title,
    required String overview,
    required MeetingAnalysisResult analysis,
    required List<({File file, String caption})> topicImages,
  }) async {
    final mediaEntries = <({String rid, String target, Uint8List bytes})>[];
    final bodyParts = StringBuffer();
    var nextRid = 2;
    var nextPicId = 1;

    Future<void> embedImage(File imgFile, String caption) async {
      if (!await imgFile.exists()) return;
      final raw = await imgFile.readAsBytes();
      if (raw.length < 64) return;
      final dotIdx = imgFile.path.lastIndexOf('.');
      final ext =
          dotIdx >= 0 ? imgFile.path.substring(dotIdx + 1).toLowerCase() : '';
      if (ext != 'png' && ext != 'jpg' && ext != 'jpeg') return;
      final rid = 'rId${nextRid++}';
      final target = 'media/img_${mediaEntries.length + 1}.$ext';
      mediaEntries.add((rid: rid, target: target, bytes: raw));
      final (w, h) = _readImageSize(raw);
      bodyParts.write(_pImage(rid, nextPicId++, imgFile.uri.pathSegments.last, w, h));
      if (caption.isNotEmpty) {
        bodyParts.write(_pText(caption, italic: true));
      }
    }

    final cleanTitle =
        title.trim().isEmpty ? 'Complete Topic Guide & Visual Explanations' : title.trim();
    bodyParts.write(_pText(cleanTitle, style: 'Title'));
    bodyParts.write(
      _pText('Simple Plain-English Topic Guide & Visual Diagrams', style: 'Heading2'),
    );
    bodyParts.write(
      _pText(overview.trim().isEmpty ? analysis.executiveSummary : overview.trim()),
    );

    final topics = analysis.topicExplanations;
    if (topics.isNotEmpty) {
      bodyParts.write(_pText('Topics Covered & Visual Explanations', style: 'Heading1'));
      for (var i = 0; i < topics.length; i++) {
        final te = topics[i];
        bodyParts.write(_pText('${i + 1}. ${te.topic}', style: 'Heading2'));
        bodyParts.write(_pText(te.simpleMeaning, boldPrefix: 'Simple Meaning: '));
        if (i < topicImages.length) {
          await embedImage(topicImages[i].file, topicImages[i].caption);
        }
        for (final ext in const ['png', 'jpg', 'jpeg']) {
          final refFile = File(
            '${outFile.parent.path}${Platform.pathSeparator}diagrams${Platform.pathSeparator}topic_${i + 1}_ref.$ext',
          );
          if (await refFile.exists()) {
            await embedImage(refFile, 'Reference Illustration — ${te.topic}');
            break;
          }
        }
        if (te.howSpeakerExplained.isNotEmpty) {
          bodyParts.write(
            _pText(te.howSpeakerExplained, boldPrefix: 'How It Works: '),
          );
        }
        if (te.realExample.isNotEmpty) {
          bodyParts.write(
            _pText(te.realExample, boldPrefix: 'Worked Example: ', fill: 'EEF2FF'),
          );
        }
        if (te.workflowSteps.isNotEmpty) {
          bodyParts.write(_pText('Step-by-Step Guide:', boldPrefix: ''));
          for (var s = 0; s < te.workflowSteps.length; s++) {
            bodyParts.write(_pText('  ${s + 1}. ${te.workflowSteps[s]}'));
          }
        }
      }
    } else {
      for (final img in topicImages) {
        await embedImage(img.file, img.caption);
      }
    }

    final outcomes = analysis.decisionsMade
        .where((d) => !d.toLowerCase().contains('no explicit decisions'))
        .toList();
    if (outcomes.isNotEmpty) {
      bodyParts.write(_pText('Key Principles & Rules to Remember', style: 'Heading1'));
      for (final d in outcomes) {
        bodyParts.write(_pText('• $d'));
      }
    }

    if (analysis.importantPoints.isNotEmpty) {
      bodyParts.write(_pText('Core Takeaways', style: 'Heading1'));
      for (final pt in analysis.importantPoints) {
        bodyParts.write(_pText('• $pt'));
      }
    }

    if (analysis.actionItems.isNotEmpty) {
      bodyParts.write(_pText('Practice & Next Steps', style: 'Heading1'));
      for (final a in analysis.actionItems) {
        bodyParts.write(_pText('☐ $a'));
      }
    }

    if (analysis.risksAndBlockers.isNotEmpty) {
      bodyParts.write(_pText('Common Mistakes & Watch-Outs', style: 'Heading1'));
      for (final r in analysis.risksAndBlockers) {
        bodyParts.write(_pText('• $r', fill: 'FEF3C7'));
      }
    }

    final documentXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<w:body>'
        '${bodyParts.toString()}'
        '<w:sectPr><w:pgSz w:w="12240" w:h="15840"/>'
        '<w:pgMar w:top="1080" w:right="1080" w:bottom="1080" w:left="1080"/></w:sectPr>'
        '</w:body></w:document>';

    final relsParts = StringBuffer(
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>',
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
    addText('word/_rels/document.xml.rels', docRelsXml);
    addText('word/document.xml', documentXml);
    for (final m in mediaEntries) {
      archive.addFile(ArchiveFile('word/${m.target}', m.bytes.length, m.bytes));
    }

    if (!await outFile.parent.exists()) {
      await outFile.parent.create(recursive: true);
    }
    final encoded = ZipEncoder().encode(archive);
    await outFile.writeAsBytes(encoded);
    return outFile;
  }
}
