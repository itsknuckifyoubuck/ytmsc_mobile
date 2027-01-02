import 'package:flutter/material.dart';
import '../models/download_task.dart';
import '../services/download_queue.dart';
import 'tag_editor_sheet.dart';

enum _QueueFilter { all, done, error }

class QueueBottomSheet extends StatefulWidget {
  final DownloadQueueManager manager;

  const QueueBottomSheet({super.key, required this.manager});

  @override
  State<QueueBottomSheet> createState() => _QueueBottomSheetState();
}

class _QueueBottomSheetState extends State<QueueBottomSheet> {
  _QueueFilter _filter = _QueueFilter.all;
  final Set<String> _expandedIds = {};

  void _openTagEditor(TrackResult track) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TagEditorSheet(
        manager: widget.manager,
        track: track,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.manager,
      builder: (context, _) {
        final tasks = widget.manager.sessionTasks.where((t) {
          if (_filter == _QueueFilter.done) return t.status == TaskStatus.done;
          if (_filter == _QueueFilter.error) return t.status == TaskStatus.error;
          return true;
        }).toList();

        return Container(
          height: MediaQuery.of(context).size.height * 0.82,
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
                      'SESSION QUEUE',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const Spacer(),
                    if (widget.manager.sessionTasks
                        .any((t) => t.status == TaskStatus.done))
                      TextButton(
                        onPressed: widget.manager.clearFinished,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF8E8E9A),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        child: const Text(
                          'Clear done',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close,
                          color: Colors.white, size: 20),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    _buildFilterChip(
                      'All (${widget.manager.totalCount})',
                      _QueueFilter.all,
                    ),
                    const SizedBox(width: 8),
                    _buildFilterChip(
                      'Done (${widget.manager.sessionTasks.where((t) => t.status == TaskStatus.done).length})',
                      _QueueFilter.done,
                    ),
                    const SizedBox(width: 8),
                    _buildFilterChip(
                      'Error (${widget.manager.errorCount})',
                      _QueueFilter.error,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Divider(height: 1, color: Color(0xFF1F1F26)),
              Expanded(
                child: tasks.isEmpty
                    ? const Center(
                        child: Text(
                          'No items in this filter',
                          style: TextStyle(
                            color: Color(0xFF666672),
                            fontSize: 13,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: tasks.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, index) =>
                            _buildTaskCard(tasks[index]),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFilterChip(String label, _QueueFilter value) {
    final selected = _filter == value;
    return GestureDetector(
      onTap: () => setState(() => _filter = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? Colors.white : const Color(0xFF121216),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: selected ? Colors.white : const Color(0xFF26262E),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? const Color(0xFF050506) : const Color(0xFF9A9AA6),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildTaskCard(DownloadTask task) {
    final isExpanded = _expandedIds.contains(task.id);
    final isError = task.status == TaskStatus.error;
    final isDone = task.status == TaskStatus.done;

    Color badgeColor;
    String badgeText;
    switch (task.status) {
      case TaskStatus.waiting:
        badgeColor = const Color(0xFF8E8E9A);
        badgeText = 'WAITING';
        break;
      case TaskStatus.downloading:
        badgeColor = Colors.white;
        badgeText = 'DOWNLOADING';
        break;
      case TaskStatus.tagging:
        badgeColor = Colors.white;
        badgeText = 'TAGGING';
        break;
      case TaskStatus.done:
        badgeColor = const Color(0xFF00FF66);
        badgeText = 'DONE';
        break;
      case TaskStatus.error:
        badgeColor = const Color(0xFFFF4D4D);
        badgeText = 'ERROR';
        break;
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF0E0E12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isError
              ? const Color(0xFF552222)
              : const Color(0xFF23232B),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: badgeColor.withValues(alpha: 0.5)),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    color: badgeColor,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${task.platform == PlatformType.ytm ? 'YTM' : 'SC'} • ${task.releaseType == ReleaseType.single ? 'Single' : 'Album/EP'}',
                style: const TextStyle(
                  color: Color(0xFF8E8E9A),
                  fontSize: 11,
                ),
              ),
              const Spacer(),
              if (isDone && task.results.isNotEmpty)
                GestureDetector(
                  onTap: () {
                    setState(() {
                      if (isExpanded) {
                        _expandedIds.remove(task.id);
                      } else {
                        _expandedIds.add(task.id);
                      }
                    });
                  },
                  child: Row(
                    children: [
                      Text(
                        isExpanded ? 'Hide ID3' : 'ID3 & Edit',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Icon(
                        isExpanded
                            ? Icons.keyboard_arrow_up
                            : Icons.keyboard_arrow_down,
                        color: Colors.white,
                        size: 16,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            task.url,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 4),
          Text(
            isError ? (task.errorMessage ?? 'Unknown error') : task.progressText,
            style: TextStyle(
              color: isError
                  ? const Color(0xFFFF6B6B)
                  : const Color(0xFF8E8E9A),
              fontSize: 12,
            ),
          ),
          if (isError) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 32,
              child: OutlinedButton.icon(
                onPressed: () => widget.manager.retryTask(task.id),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFF3A3A44)),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                icon: const Icon(Icons.refresh, size: 15),
                label: const Text(
                  'Retry',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
          if (isExpanded && task.results.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Divider(height: 1, color: Color(0xFF23232B)),
            const SizedBox(height: 8),
            ...task.results.map(
              (r) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GestureDetector(
                  onTap: () => _openTagEditor(r),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF050506),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFF1E1E24)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                r.relativePath,
                                style: const TextStyle(
                                  color: Color(0xFF00FF66),
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.edit,
                              color: Color(0xFF8E8E9A),
                              size: 13,
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'TIT2: ${r.tit2}  |  TPE1: ${r.tpe1}\n'
                          'TPE2: ${r.tpe2}  |  TALB: ${r.talb}\n'
                          'TRCK: ${r.trck}  |  TPOS: ${r.tpos}  |  APIC: ${r.hasCover ? 'JPG' : '—'}',
                          style: const TextStyle(
                            color: Color(0xFF9A9AA6),
                            fontSize: 11,
                            fontFamily: 'monospace',
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
