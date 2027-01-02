import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../models/download_task.dart';
import '../services/download_queue.dart';
import '../utils/id3_writer.dart';

enum CoverSizePreset {
  p500('500x500 (MP3 players)', 500, 500),
  p1000('1000x1000', 1000, 1000),
  p300('300x300', 300, 300),
  custom('Custom', 500, 500),
  original('Original', 0, 0);

  final String label;
  final int width;
  final int height;

  const CoverSizePreset(this.label, this.width, this.height);
}

enum CoverScaleMode {
  fit('Fit'),
  stretch('Stretch'),
  scale('Scale');

  final String label;
  const CoverScaleMode(this.label);
}

class TagEditorSheet extends StatefulWidget {
  final DownloadQueueManager manager;
  final TrackResult track;

  const TagEditorSheet({
    super.key,
    required this.manager,
    required this.track,
  });

  @override
  State<TagEditorSheet> createState() => _TagEditorSheetState();
}

class _TagEditorSheetState extends State<TagEditorSheet> {
  static const _frameLabels = <String, String>{
    'TIT2': 'Title (TIT2)',
    'TPE1': 'Artist (TPE1)',
    'TPE2': 'Album Artist (TPE2)',
    'TALB': 'Album (TALB)',
    'TRCK': 'Track (TRCK)',
    'TPOS': 'Disc (TPOS)',
  };

  late final TextEditingController _fileNameController;
  final TextEditingController _customWController =
      TextEditingController(text: '500');
  final TextEditingController _customHController =
      TextEditingController(text: '500');

  final Map<String, TextEditingController> _frameControllers = {};
  Uint8List? _coverBytes;
  bool _coverModified = false;
  bool _loading = true;
  bool _saving = false;
  String? _loadError;

  CoverSizePreset _sizePreset = CoverSizePreset.p500;
  CoverScaleMode _scaleMode = CoverScaleMode.fit;

  @override
  void initState() {
    super.initState();
    _fileNameController = TextEditingController(text: widget.track.fileName);
    _loadTags();
  }

  @override
  void dispose() {
    _fileNameController.dispose();
    _customWController.dispose();
    _customHController.dispose();
    for (final c in _frameControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadTags() async {
    try {
      final file = File(widget.track.filePath);
      if (!await file.exists()) {
        throw Exception('File not found: ${widget.track.filePath}');
      }
      final data = await Id3Writer.readTags(file);
      for (final entry in data.textFrames.entries) {
        _frameControllers[entry.key] = TextEditingController(text: entry.value);
      }
      if (mounted) {
        setState(() {
          _coverBytes = data.coverBytes;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadError = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickCoverImage() async {
    final files = await FilePicker.pickFiles(
      type: FileType.image,
    );
    if (files.isEmpty) return;

    final picked = files.first;
    final path = picked.path;
    if (path == null || path.isEmpty) return;
    final bytes = await File(path).readAsBytes();
    if (bytes.isEmpty) return;

    if (mounted) {
      setState(() {
        _coverBytes = bytes;
        _coverModified = true;
      });
    }
  }

  Uint8List? _processCoverBytes(Uint8List? sourceBytes) {
    if (sourceBytes == null || sourceBytes.isEmpty) return null;
    if (!_coverModified && _sizePreset == CoverSizePreset.original) {
      return null; // Keep existing APIC bytes untouched
    }

    final decoded = img.decodeImage(sourceBytes);
    if (decoded == null) {
      throw Exception('Unable to decode selected cover image.');
    }

    img.Image output = decoded;

    if (_sizePreset != CoverSizePreset.original) {
      final targetW = _sizePreset == CoverSizePreset.custom
          ? (int.tryParse(_customWController.text.trim()) ?? 500)
              .clamp(32, 4096)
          : _sizePreset.width;
      final targetH = _sizePreset == CoverSizePreset.custom
          ? (int.tryParse(_customHController.text.trim()) ?? 500)
              .clamp(32, 4096)
          : _sizePreset.height;

      switch (_scaleMode) {
        case CoverScaleMode.fit:
          final scale = math.min(
            targetW / decoded.width,
            targetH / decoded.height,
          );
          final fitW = math.max(1, (decoded.width * scale).round());
          final fitH = math.max(1, (decoded.height * scale).round());
          output = img.copyResize(
            decoded,
            width: fitW,
            height: fitH,
            interpolation: img.Interpolation.average,
          );
          break;
        case CoverScaleMode.stretch:
          output = img.copyResize(
            decoded,
            width: targetW,
            height: targetH,
            interpolation: img.Interpolation.average,
          );
          break;
        case CoverScaleMode.scale:
          final scale = math.max(
            targetW / decoded.width,
            targetH / decoded.height,
          );
          final scaledW = math.max(targetW, (decoded.width * scale).round());
          final scaledH = math.max(targetH, (decoded.height * scale).round());
          final resized = img.copyResize(
            decoded,
            width: scaledW,
            height: scaledH,
            interpolation: img.Interpolation.average,
          );
          final cropX = ((scaledW - targetW) / 2).round();
          final cropY = ((scaledH - targetH) / 2).round();
          output = img.copyCrop(
            resized,
            x: cropX,
            y: cropY,
            width: targetW,
            height: targetH,
          );
          break;
      }
    }

    return Uint8List.fromList(img.encodeJpg(output, quality: 92));
  }

  Future<void> _saveChanges() async {
    if (_saving) return;
    setState(() => _saving = true);

    try {
      var rawName = _fileNameController.text.trim();
      if (rawName.isEmpty) {
        throw Exception('File name cannot be empty.');
      }
      if (!rawName.toLowerCase().endsWith('.mp3')) {
        rawName = '$rawName.mp3';
      }
      rawName = rawName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      final oldFile = File(widget.track.filePath);
      if (!await oldFile.exists()) {
        throw Exception('Source MP3 file no longer exists.');
      }

      var targetFile = oldFile;
      var newRelPath = widget.track.relativePath;
      if (rawName != widget.track.fileName) {
        final newPath = '${oldFile.parent.path}/$rawName';
        if (newPath != oldFile.path) {
          final dest = File(newPath);
          if (await dest.exists()) {
            await dest.delete();
          }
          targetFile = await oldFile.rename(newPath);
          final slashIdx = widget.track.relativePath.lastIndexOf('/');
          newRelPath = slashIdx >= 0
              ? '${widget.track.relativePath.substring(0, slashIdx + 1)}$rawName'
              : rawName;
        }
      }

      final updatedFrames = <String, String>{};
      for (final entry in _frameControllers.entries) {
        updatedFrames[entry.key] = entry.value.text;
      }

      final processedCover = _processCoverBytes(_coverBytes);

      await Id3Writer.updateTagsInPlace(
        mp3File: targetFile,
        updatedTextFrames: updatedFrames,
        newCoverJpgBytes: processedCover,
      );

      final updatedTrack = widget.track.copyWith(
        fileName: rawName,
        relativePath: newRelPath,
        filePath: targetFile.path,
        tit2: updatedFrames['TIT2'] ?? widget.track.tit2,
        tpe1: updatedFrames['TPE1'] ?? widget.track.tpe1,
        tpe2: updatedFrames['TPE2'] ?? widget.track.tpe2,
        talb: updatedFrames['TALB'] ?? widget.track.talb,
        trck: updatedFrames['TRCK'] ?? widget.track.trck,
        tpos: updatedFrames['TPOS'] ?? widget.track.tpos,
        hasCover: processedCover != null || _coverBytes != null,
      );

      widget.manager.updateTrackResult(widget.track.filePath, updatedTrack);
      widget.manager.log('[TAG EDITOR] Updated: $newRelPath');

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: const Color(0xFF552222),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      padding: EdgeInsets.only(bottom: bottomInset),
      decoration: const BoxDecoration(
        color: Color(0xFF0A0A0C),
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
        border: Border(
          top: BorderSide(color: Color(0xFF2A2A32), width: 1),
        ),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFF2E2E36),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Row(
              children: [
                const Text(
                  'TAG EDITOR',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                  ),
                ),
                const Spacer(),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, color: Colors.white, size: 20),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFF1F1F26)),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  )
                : _loadError != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            _loadError!,
                            style: const TextStyle(
                              color: Color(0xFFFF6B6B),
                              fontSize: 13,
                            ),
                          ),
                        ),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildField('File Name (.mp3)', _fileNameController),
                            const SizedBox(height: 12),
                            ..._frameControllers.entries.map(
                              (e) => Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _buildField(
                                  _frameLabels[e.key] ?? e.key,
                                  e.value,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'COVER ART',
                              style: TextStyle(
                                color: Color(0xFF8E8E9A),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF0E0E12),
                                borderRadius: BorderRadius.circular(8),
                                border:
                                    Border.all(color: const Color(0xFF23232B)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        width: 84,
                                        height: 84,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF050506),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                            color: const Color(0xFF26262E),
                                          ),
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: _coverBytes != null
                                            ? Image.memory(
                                                _coverBytes!,
                                                fit: BoxFit.cover,
                                              )
                                            : const Icon(
                                                Icons.music_note,
                                                color: Color(0xFF555562),
                                                size: 32,
                                              ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            OutlinedButton.icon(
                                              onPressed: _pickCoverImage,
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: Colors.white,
                                                side: const BorderSide(
                                                    color: Color(0xFF3A3A44)),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                              ),
                                              icon: const Icon(Icons.image,
                                                  size: 16),
                                              label: const Text(
                                                'Change Cover',
                                                style: TextStyle(fontSize: 12.5),
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            const Text(
                                              '500x500 recommended for hardware MP3 players.',
                                              style: TextStyle(
                                                color: Color(0xFF777784),
                                                fontSize: 11,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  _buildDropdown<CoverSizePreset>(
                                    label: 'Cover size',
                                    value: _sizePreset,
                                    items: CoverSizePreset.values
                                        .map((p) => (p, p.label))
                                        .toList(),
                                    onChanged: (v) =>
                                        setState(() => _sizePreset = v),
                                  ),
                                  if (_sizePreset ==
                                      CoverSizePreset.custom) ...[
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: _buildField(
                                            'Width (px)',
                                            _customWController,
                                            keyboardType: TextInputType.number,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: _buildField(
                                            'Height (px)',
                                            _customHController,
                                            keyboardType: TextInputType.number,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  if (_sizePreset !=
                                      CoverSizePreset.original) ...[
                                    const SizedBox(height: 8),
                                    _buildDropdown<CoverScaleMode>(
                                      label: 'Scaling',
                                      value: _scaleMode,
                                      items: CoverScaleMode.values
                                          .map((m) => (m, m.label))
                                          .toList(),
                                      onChanged: (v) =>
                                          setState(() => _scaleMode = v),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              height: 44,
                              child: ElevatedButton(
                                onPressed: _saving ? null : _saveChanges,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: const Color(0xFF050506),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                child: Text(
                                  _saving ? 'Saving...' : 'Save Changes',
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildField(
    String label,
    TextEditingController controller, {
    TextInputType? keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF8E8E9A),
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontFamily: 'monospace',
          ),
          decoration: InputDecoration(
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            filled: true,
            fillColor: const Color(0xFF050506),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Color(0xFF23232B)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(6),
              borderSide: const BorderSide(color: Colors.white),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDropdown<T>({
    required String label,
    required T value,
    required List<(T, String)> items,
    required ValueChanged<T> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 90,
          child: Text(
            label,
            style: const TextStyle(
              color: Color(0xFF8E8E9A),
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF050506),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFF23232B)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<T>(
                value: value,
                isExpanded: true,
                dropdownColor: const Color(0xFF141418),
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
                items: items
                    .map(
                      (item) => DropdownMenuItem<T>(
                        value: item.$1,
                        child: Text(item.$2),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) onChanged(v);
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
