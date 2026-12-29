import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hexel/core/binary_document.dart';
import 'package:hexel/core/diff_engine.dart';
import 'package:hexel/core/encoding.dart';
import 'package:hexel/core/search_engine.dart';
import 'package:hexel/core/value_inspector.dart';
import 'package:hexel/widgets/hex_editor_controller.dart';

void main() {
  group('BinaryDocument (Piece Table & File I/O)', () {
    test('overwrite, insert, delete, modified flags, and Undo/Redo', () {
      final doc = BinaryDocument.fromBytes(Uint8List.fromList([0x01, 0x02, 0x03, 0x04]));
      expect(doc.length, 4);
      expect(doc.isDirty, isFalse);

      // Overwrite byte 1 -> 0xAA
      doc.overwriteByte(1, 0xAA);
      expect(doc.readBytes(0, 4), [0x01, 0xAA, 0x03, 0x04]);
      expect(doc.readSlice(0, 4).modifiedFlags, [false, true, false, false]);
      expect(doc.isDirty, isTrue);

      // Insert [0xBB, 0xCC] at offset 2
      doc.insertBytes(2, Uint8List.fromList([0xBB, 0xCC]));
      expect(doc.length, 6);
      expect(doc.readBytes(0, 6), [0x01, 0xAA, 0xBB, 0xCC, 0x03, 0x04]);

      // Delete 2 bytes at offset 1
      doc.deleteBytes(1, 2);
      expect(doc.length, 4);
      expect(doc.readBytes(0, 4), [0x01, 0xCC, 0x03, 0x04]);

      // Undo all 3 operations
      doc.undo(0);
      expect(doc.readBytes(0, 6), [0x01, 0xAA, 0xBB, 0xCC, 0x03, 0x04]);
      doc.undo(0);
      expect(doc.readBytes(0, 4), [0x01, 0xAA, 0x03, 0x04]);
      doc.undo(0);
      expect(doc.readBytes(0, 4), [0x01, 0x02, 0x03, 0x04]);
      expect(doc.isDirty, isFalse);

      // Redo
      doc.redo(0);
      expect(doc.readBytes(0, 4), [0x01, 0xAA, 0x03, 0x04]);
      expect(doc.isDirty, isTrue);
    });

    test('openFile and safe atomic save round-trip', () async {
      final tmpDir = await Directory.systemTemp.createTemp('hexel_test_');
      try {
        final filePath = '${tmpDir.path}/test.bin';
        await File(filePath).writeAsBytes(List.generate(1024, (i) => i & 0xFF));

        final doc = await BinaryDocument.openFile(filePath);
        expect(doc.length, 1024);
        expect(doc.readBytes(10, 4), [10, 11, 12, 13]);

        doc.overwriteBytes(10, Uint8List.fromList([0xDE, 0xAD, 0xBE, 0xEF]));
        await doc.save();

        expect(doc.isDirty, isFalse);
        expect(doc.readBytes(10, 4), [0xDE, 0xAD, 0xBE, 0xEF]);
        expect(doc.readSlice(10, 4).modifiedFlags, [false, false, false, false]);

        final diskBytes = await File(filePath).readAsBytes();
        expect(diskBytes.sublist(10, 14), [0xDE, 0xAD, 0xBE, 0xEF]);
        await doc.dispose();
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });

  group('BinarySearchEngine', () {
    test('hex wildcard search and replaceAll with single undo', () {
      final doc = BinaryDocument.fromBytes(Uint8List.fromList([
        0x4D, 0x5A, 0x11, 0x00,
        0xFF, 0xFF,
        0x4D, 0x5A, 0x99, 0x00,
      ]));

      final query = SearchQuery.parseHex('4D 5A ?? 00');
      expect(BinarySearchEngine.findNext(doc, query, 0), 0);
      expect(BinarySearchEngine.findNext(doc, query, 1), 6);
      expect(BinarySearchEngine.findNext(doc, query, 7, wrap: true), 0);
      expect(BinarySearchEngine.findPrevious(doc, query, 5), 0);
      expect(BinarySearchEngine.findAll(doc, query), [0, 6]);

      final count = BinarySearchEngine.replaceAll(
        doc,
        query,
        Uint8List.fromList([0x90, 0x90]),
      );
      expect(count, 2);
      expect(doc.readBytes(0, doc.length), [0x90, 0x90, 0xFF, 0xFF, 0x90, 0x90]);

      // Single undo restores both replacements
      doc.undo(0);
      expect(doc.length, 10);
      expect(doc.readBytes(6, 4), [0x4D, 0x5A, 0x99, 0x00]);
    });

    test('Shift-JIS and UTF-8 text search', () {
      final sjisBytes = BinaryTextCodec.encode('スターリング次世代', TextEncoding.shiftJis);
      final doc = BinaryDocument.fromBytes(Uint8List.fromList([0x00, 0x00, ...sjisBytes, 0x00]));

      final q = SearchQuery.fromText('次世代', TextEncoding.shiftJis);
      final found = BinarySearchEngine.findNext(doc, q, 0);
      expect(found, isNotNull);
      expect(found! > 2, isTrue);

      final spans = BinaryTextCodec.decodeRow(sjisBytes, TextEncoding.shiftJis);
      expect(spans.map((s) => s.text).join(), 'スターリング次世代');
    });
  });

  group('BinaryDiffEngine', () {
    test('detects modified regions and trailing extra bytes', () {
      final a = BinaryDocument.fromBytes(Uint8List.fromList([0x01, 0x02, 0x03, 0x04, 0x05]));
      final b = BinaryDocument.fromBytes(Uint8List.fromList([0x01, 0xFF, 0xEE, 0x04, 0x05, 0x06, 0x07]));

      final diff = BinaryDiffEngine.compare(a, b);
      expect(diff.isIdentical, isFalse);
      expect(diff.regions.length, 2);
      expect(diff.regions[0].start, 1);
      expect(diff.regions[0].length, 2);
      expect(diff.regions[0].kind, DiffKind.modified);
      expect(diff.regions[1].start, 5);
      expect(diff.regions[1].length, 2);
      expect(diff.regions[1].kind, DiffKind.onlyInRight);
      expect(diff.diffByteCount, 4);

      expect(diff.kindAt(0), isNull);
      expect(diff.kindAt(2), DiffKind.modified);
      expect(diff.kindAt(6), DiffKind.onlyInRight);
      expect(diff.nextDiffOffset(0), 1);
      expect(diff.nextDiffOffset(1), 5);
      expect(diff.prevDiffOffset(5), 1);
    });

    test('stops early at maxRegions (100) and sets truncated flag', () {
      // 300 bytes with alternating diffs (150 distinct regions)
      final a = BinaryDocument.fromBytes(Uint8List(300));
      final bBytes = Uint8List(300);
      for (int i = 0; i < 300; i += 2) {
        bBytes[i] = 0xFF;
      }
      final b = BinaryDocument.fromBytes(bBytes);

      final diff = BinaryDiffEngine.compare(a, b);
      expect(diff.regions.length, 100);
      expect(diff.truncated, isTrue);
    });
  });

  group('HexEditorController', () {
    test('typing hex pairs in OVR mode advances to EOF and appends next bytes', () {
      final doc = BinaryDocument.empty();
      final ctrl = HexEditorController(doc);

      // Type "AA"
      ctrl.inputHexNibble(0xA);
      expect(ctrl.cursorOffset, 0);
      expect(ctrl.lowNibble, isTrue);
      ctrl.inputHexNibble(0xA);
      expect(ctrl.cursorOffset, 1); // auto-advances to byte 1 (EOF)
      expect(ctrl.lowNibble, isFalse);

      // Type "BB"
      ctrl.inputHexNibble(0xB);
      ctrl.inputHexNibble(0xB);
      expect(ctrl.cursorOffset, 2);
      expect(doc.readBytes(0, doc.length), [0xAA, 0xBB]);
    });
  });

  group('ValueInspectorEngine', () {
    test('decodes Little/Big endian signed/unsigned/float accurately', () {
      // 0xFE, 0xFF = -2 (int16 LE), 65534 (uint16 LE), -257 (int16 BE), 65279 (uint16 BE)
      // 0x00, 0x00, 0x80, 0x3F = 1.0 (float32 LE)
      final doc = BinaryDocument.fromBytes(Uint8List.fromList([
        0xFE, 0xFF,
        0x00, 0x00, 0x80, 0x3F,
      ]));

      final leSigned = ValueInspectorEngine.decode(
        doc,
        0,
        const InspectorConfig(
          endian: InspectorEndian.little,
          bitWidth: InspectorBitWidth.bits16,
          valueType: InspectorValueType.signed,
        ),
      );
      expect(leSigned.rawValue, '-2');

      final leUnsigned = ValueInspectorEngine.decode(
        doc,
        0,
        const InspectorConfig(
          endian: InspectorEndian.little,
          bitWidth: InspectorBitWidth.bits16,
          valueType: InspectorValueType.unsigned,
        ),
      );
      expect(leUnsigned.formattedValue, '65,534');

      final beSigned = ValueInspectorEngine.decode(
        doc,
        0,
        const InspectorConfig(
          endian: InspectorEndian.big,
          bitWidth: InspectorBitWidth.bits16,
          valueType: InspectorValueType.signed,
        ),
      );
      expect(beSigned.rawValue, '-257');

      final f32 = ValueInspectorEngine.decode(
        doc,
        2,
        const InspectorConfig(
          endian: InspectorEndian.little,
          bitWidth: InspectorBitWidth.bits32,
          valueType: InspectorValueType.float,
        ),
      );
      expect(double.parse(f32.rawValue), closeTo(1.0, 1e-6));
    });

    test('decodes 24-bit ADS1294, 12-bit BM1422, and 14-bit left-justified STM IMU', () {
      final doc = BinaryDocument.fromBytes(Uint8List.fromList([
        0x80, 0x00, 0x00, // ADS1294 24-bit BE signed = -8,388,608
        0xFF, 0x0F, // BM1422 12-bit LE signed (right-aligned) = -1
        0xFC, 0xFF, // STM IMU 14-bit LE signed (left-justified >> 2) = -1
      ]));

      final ads = ValueInspectorEngine.decode(
        doc,
        0,
        const InspectorConfig(
          endian: InspectorEndian.big,
          bitWidth: InspectorBitWidth.bits24,
          valueType: InspectorValueType.signed,
        ),
      );
      expect(ads.rawValue, '-8388608');
      expect(ads.formattedValue, '-8,388,608');

      final bm = ValueInspectorEngine.decode(
        doc,
        3,
        const InspectorConfig(
          endian: InspectorEndian.little,
          bitWidth: InspectorBitWidth.bits16,
          valueType: InspectorValueType.signed,
          effectiveBits: 12,
        ),
      );
      expect(bm.rawValue, '-1');

      final stm = ValueInspectorEngine.decode(
        doc,
        5,
        const InspectorConfig(
          endian: InspectorEndian.little,
          bitWidth: InspectorBitWidth.bits16,
          valueType: InspectorValueType.signed,
          effectiveBits: 14,
          rightShift: 2,
        ),
      );
      expect(stm.rawValue, '-1');
    });
  });
}
