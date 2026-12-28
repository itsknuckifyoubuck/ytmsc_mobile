import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/download_task.dart';
import 'services/download_queue.dart';
import 'ui/queue_sheet.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Color(0xFF050506),
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: Color(0xFF050506),
    systemNavigationBarIconBrightness: Brightness.light,
  ));

  final manager = DownloadQueueManager();
  await manager.init();

  runApp(YtmscApp(manager: manager));
}

class YtmscApp extends StatelessWidget {
  final DownloadQueueManager manager;

  const YtmscApp({super.key, required this.manager});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'YTMSC',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF050506),
        colorScheme: const ColorScheme.dark(
          surface: Color(0xFF050506),
          primary: Colors.white,
          onPrimary: Color(0xFF050506),
          secondary: Color(0xFF1A1A20),
        ),
        useMaterial3: true,
      ),
      home: HomeScreen(manager: manager),
    );
  }
}

class HomeScreen extends StatefulWidget {
  final DownloadQueueManager manager;

  const HomeScreen({super.key, required this.manager});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _urlController = TextEditingController();
  final ScrollController _logScrollController = ScrollController();

  PlatformType _platform = PlatformType.ytm;
  ReleaseType _releaseType = ReleaseType.album;
  int _lastLogCount = 0;

  @override
  void dispose() {
    _urlController.dispose();
    _logScrollController.dispose();
    super.dispose();
  }

  Future<void> _pickDirectory({required bool isAlbums}) async {
    final selected = await FilePicker.getDirectoryPath();
    if (selected != null && selected.isNotEmpty) {
      final accepted = isAlbums
          ? await widget.manager.setAlbumsDir(selected)
          : await widget.manager.setSinglesDir(selected);

      if (Platform.isIOS && !accepted && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'iOS povoluje zápis jen do složky aplikace. Soubory najdeš v: Soubory → V mém iPhonu → YTMSC',
            ),
            backgroundColor: Color(0xFF1E1E24),
          ),
        );
      }
    }
  }

  Future<void> _pasteUrl() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isNotEmpty) {
      setState(() {
        _urlController.text = text;
        if (text.contains('soundcloud.com')) {
          _platform = PlatformType.sc;
        } else if (text.contains('youtube.com') || text.contains('youtu.be')) {
          _platform = PlatformType.ytm;
        }
      });
    }
  }

  void _submitDownload() {
    final url = _urlController.text.trim();
    if (!url.startsWith('http')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vlož platný URL odkaz (YouTube Music nebo SoundCloud).'),
          backgroundColor: Color(0xFF1E1E24),
        ),
      );
      return;
    }

    widget.manager.enqueue(
      url: url,
      platform: _platform,
      releaseType: _releaseType,
    );
    _urlController.clear();
  }

  void _openQueueSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => QueueBottomSheet(manager: widget.manager),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.manager,
      builder: (context, _) {
        final logs = widget.manager.logs;
        if (logs.length != _lastLogCount) {
          _lastLogCount = logs.length;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_logScrollController.hasClients) {
              _logScrollController.jumpTo(
                _logScrollController.position.maxScrollExtent,
              );
            }
          });
        }

        return Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
              child: Column(
                children: [
                  // Horní lišta: YTMSC + tlačítko Fronta vpravo nahoře
                  Row(
                    children: [
                      const Text(
                        'YTMSC',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const Spacer(),
                      _buildQueueButton(),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 2 řádky pro výběr složek (bez nadpisů)
                  _buildDirRow(
                    tag: 'ALBUMS',
                    path: widget.manager.albumsDir,
                    onTap: () => _pickDirectory(isAlbums: true),
                  ),
                  const SizedBox(height: 8),
                  _buildDirRow(
                    tag: 'SINGLES',
                    path: widget.manager.singlesDir,
                    onTap: () => _pickDirectory(isAlbums: false),
                  ),
                  const SizedBox(height: 10),

                  // Přepínač platformy
                  _buildSegmented<PlatformType>(
                    value: _platform,
                    items: const [
                      (PlatformType.ytm, 'YouTube Music'),
                      (PlatformType.sc, 'SoundCloud'),
                    ],
                    onChanged: (v) => setState(() => _platform = v),
                  ),
                  const SizedBox(height: 8),

                  // Přepínač typu vydání
                  _buildSegmented<ReleaseType>(
                    value: _releaseType,
                    items: const [
                      (ReleaseType.album, 'Album / EP / Playlist'),
                      (ReleaseType.single, 'Singl'),
                    ],
                    onChanged: (v) => setState(() => _releaseType = v),
                  ),
                  const SizedBox(height: 10),

                  // Vstupní pole URL + Vložit + Stáhnout
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0E0E12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF23232B)),
                    ),
                    child: Column(
                      children: [
                        TextField(
                          controller: _urlController,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontFamily: 'monospace',
                          ),
                          decoration: InputDecoration(
                            hintText: 'https://...',
                            hintStyle: const TextStyle(
                              color: Color(0xFF555562),
                              fontFamily: 'monospace',
                            ),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 11,
                            ),
                            filled: true,
                            fillColor: const Color(0xFF050506),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(6),
                              borderSide:
                                  const BorderSide(color: Color(0xFF23232B)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(6),
                              borderSide:
                                  const BorderSide(color: Colors.white),
                            ),
                          ),
                          onSubmitted: (_) => _submitDownload(),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: SizedBox(
                                height: 40,
                                child: OutlinedButton(
                                  onPressed: _pasteUrl,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: const BorderSide(
                                        color: Color(0xFF2E2E38)),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                  child: const Text(
                                    'Vložit',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 3,
                              child: SizedBox(
                                height: 40,
                                child: ElevatedButton(
                                  onPressed: _submitDownload,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: const Color(0xFF050506),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                  child: const Text(
                                    'Stáhnout',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Terminálový log zabírající zbytek obrazovky
                  Expanded(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF08080A),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF1E1E26)),
                      ),
                      child: ListView.builder(
                        controller: _logScrollController,
                        itemCount: logs.length,
                        itemBuilder: (context, index) => Text(
                          logs[index],
                          style: const TextStyle(
                            color: Color(0xFF00FF66),
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                            height: 1.38,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildQueueButton() {
    final total = widget.manager.totalCount;
    final errors = widget.manager.errorCount;
    final active = widget.manager.activeCount;

    return GestureDetector(
      onTap: _openQueueSheet,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF111115),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: errors > 0
                ? const Color(0xFF662929)
                : const Color(0xFF282832),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (active > 0) ...[
              const SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 7),
            ],
            const Text(
              'Fronta',
              style: TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '$total',
                style: const TextStyle(
                  color: Color(0xFF050506),
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (errors > 0) ...[
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: const Color(0xFFFF4D4D),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '! $errors',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildDirRow({
    required String tag,
    required String path,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: const Color(0xFF0E0E12),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: const Color(0xFF23232B)),
        ),
        child: Row(
          children: [
            Container(
              width: 64,
              padding: const EdgeInsets.symmetric(vertical: 2),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFF17171D),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                tag,
                style: const TextStyle(
                  color: Color(0xFFA0A0AC),
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                path,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.folder_open,
              color: Color(0xFF8E8E9A),
              size: 17,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmented<T>({
    required T value,
    required List<(T, String)> items,
    required ValueChanged<T> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFF0E0E12),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: const Color(0xFF23232B)),
      ),
      child: Row(
        children: items.map((item) {
          final selected = item.$1 == value;
          return Expanded(
            child: GestureDetector(
              onTap: () => onChanged(item.$1),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? Colors.white : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  item.$2,
                  style: TextStyle(
                    color: selected
                        ? const Color(0xFF050506)
                        : const Color(0xFF8E8E9A),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}
