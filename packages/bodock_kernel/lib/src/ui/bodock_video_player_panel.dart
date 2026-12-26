import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../runtime/bodock_web_platform_stub.dart'
    if (dart.library.html) '../runtime/bodock_web_platform_web.dart';
import '../theme/bodock_design_system.dart';
import '../services/bodock_error_sanitizer.dart';

/// Parsed YouTube video metadata for VideoDock.
class BodockParsedYouTubeVideo {
  const BodockParsedYouTubeVideo({
    required this.videoId,
    required this.embedUrl,
    required this.watchUrl,
  });

  final String videoId;
  final String embedUrl;
  final String watchUrl;
}

/// Parses YouTube watch, short, shorts, embed, live URLs or bare 11-char IDs.
class BodockYouTubeUrlParser {
  static final RegExp _videoIdRe = RegExp(r'^[A-Za-z0-9_-]{11}$');

  static BodockParsedYouTubeVideo? parse(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return null;

    if (_videoIdRe.hasMatch(trimmed)) {
      return _build(trimmed);
    }

    var candidate = trimmed;
    if (!candidate.startsWith('http://') && !candidate.startsWith('https://')) {
      candidate = 'https://$candidate';
    }
    final uri = Uri.tryParse(candidate);
    if (uri == null || uri.host.isEmpty) return null;

    final host = uri.host.toLowerCase();
    String? id;
    if (host == 'youtu.be' || host.endsWith('.youtu.be')) {
      if (uri.pathSegments.isNotEmpty) {
        id = uri.pathSegments.first;
      }
    } else if (host == 'youtube.com' ||
        host.endsWith('.youtube.com') ||
        host == 'youtube-nocookie.com' ||
        host.endsWith('.youtube-nocookie.com')) {
      if (uri.path == '/watch' || uri.pathSegments.firstOrNull == 'watch') {
        id = uri.queryParameters['v'];
      } else if (uri.pathSegments.length >= 2) {
        final head = uri.pathSegments[0].toLowerCase();
        if (head == 'embed' || head == 'shorts' || head == 'live' || head == 'v') {
          id = uri.pathSegments[1];
        }
      }
    }

    if (id == null || !_videoIdRe.hasMatch(id)) {
      return null;
    }
    return _build(id);
  }

  static BodockParsedYouTubeVideo _build(String videoId) {
    return BodockParsedYouTubeVideo(
      videoId: videoId,
      embedUrl:
          'https://www.youtube-nocookie.com/embed/$videoId?rel=0&modestbranding=1',
      watchUrl: 'https://www.youtube.com/watch?v=$videoId',
    );
  }
}

class _SavedVideoEntry {
  const _SavedVideoEntry({
    required this.videoId,
    required this.title,
    required this.watchUrl,
  });

  final String videoId;
  final String title;
  final String watchUrl;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'videoId': videoId,
        'title': title,
        'watchUrl': watchUrl,
      };

  static _SavedVideoEntry? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final id = (raw['videoId'] ?? '').toString().trim();
    final parsed = BodockYouTubeUrlParser.parse(id);
    if (parsed == null) return null;
    final title = (raw['title'] ?? '').toString().trim();
    return _SavedVideoEntry(
      videoId: parsed.videoId,
      title: title.isEmpty ? 'YouTube 영상 (${parsed.videoId})' : title,
      watchUrl: parsed.watchUrl,
    );
  }
}

/// Native Flutter UI for VideoDock (영상 · 유튜브 보드).
class BodockVideoPlayerPanel extends StatefulWidget {
  const BodockVideoPlayerPanel({super.key});

  @override
  State<BodockVideoPlayerPanel> createState() => _BodockVideoPlayerPanelState();
}

class _BodockVideoPlayerPanelState extends State<BodockVideoPlayerPanel> {
  static const String _prefsKey = 'bodock_video_playlist_v1';

  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _titleController = TextEditingController();

  static const int _maxPlaylistItems = 15;
  static const int _maxTitleLength = 100;

  BodockParsedYouTubeVideo? _activeVideo;
  String _activeTitle = '';
  String? _validationError;
  List<_SavedVideoEntry> _playlist = <_SavedVideoEntry>[];

  /// Set as soon as the user changes the playlist (play/remove/clear) so a
  /// slow initial [SharedPreferences] load can never overwrite those changes.
  bool _playlistMutated = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPlaylist());
  }

  @override
  void dispose() {
    _urlController.dispose();
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _loadPlaylist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        debugPrint(
          '[BodockVideoPlayerPanel] Ignoring playlist payload with unexpected shape: ${decoded.runtimeType}',
        );
        return;
      }
      final loaded = <_SavedVideoEntry>[];
      for (final entry in decoded) {
        try {
          final parsed = _SavedVideoEntry.fromJson(entry);
          if (parsed != null) loaded.add(parsed);
        } catch (err) {
          debugPrint('[BodockVideoPlayerPanel] Skipping malformed playlist entry: $err');
        }
      }
      if (!mounted) return;
      setState(() {
        if (_playlistMutated) {
          // Merge: keep the user's newest entries first, then append stored
          // entries that are not already present (dedupe by videoId, cap 15).
          final seen = _playlist.map((e) => e.videoId).toSet();
          final merged = <_SavedVideoEntry>[
            ..._playlist,
            ...loaded.where((e) => seen.add(e.videoId)),
          ];
          _playlist = merged.take(_maxPlaylistItems).toList();
        } else {
          _playlist = loaded.take(_maxPlaylistItems).toList();
        }
      });
    } catch (err) {
      debugPrint(
        '[BodockVideoPlayerPanel] Failed to load playlist: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
  }

  Future<void> _savePlaylist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode(_playlist.map((e) => e.toJson()).toList()),
      );
    } catch (err) {
      debugPrint(
        '[BodockVideoPlayerPanel] Failed to save playlist: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
  }

  static String _boundedTitle(String rawTitle, String videoId) {
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty) return 'YouTube 영상 ($videoId)';
    if (trimmed.length <= _maxTitleLength) return trimmed;
    return '${trimmed.substring(0, _maxTitleLength).trim()}…';
  }

  static void _setControllerText(TextEditingController controller, String text) {
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _playFromInput({bool saveToList = true}) {
    final parsed = BodockYouTubeUrlParser.parse(_urlController.text);
    if (parsed == null) {
      setState(() {
        _validationError =
            '유효한 YouTube 링크(watch, youtu.be, shorts, embed) 또는 11자리 영상 ID를 입력해 주세요.';
      });
      return;
    }
    final title = _boundedTitle(_titleController.text, parsed.videoId);
    setState(() {
      _validationError = null;
      _activeVideo = parsed;
      _activeTitle = title;
      if (saveToList) {
        _playlistMutated = true;
        _playlist = <_SavedVideoEntry>[
          _SavedVideoEntry(
            videoId: parsed.videoId,
            title: title,
            watchUrl: parsed.watchUrl,
          ),
          ..._playlist.where((e) => e.videoId != parsed.videoId),
        ].take(_maxPlaylistItems).toList();
      }
    });
    if (saveToList) {
      unawaited(_savePlaylist());
    }
  }

  void _selectSaved(_SavedVideoEntry entry) {
    final parsed = BodockYouTubeUrlParser.parse(entry.videoId);
    if (parsed == null) {
      setState(() {
        _validationError = '저장된 영상 링크를 다시 확인할 수 없습니다. 주소를 새로 입력해 주세요.';
      });
      return;
    }
    setState(() {
      _validationError = null;
      _activeVideo = parsed;
      _activeTitle = entry.title;
      _setControllerText(_urlController, parsed.watchUrl);
      _setControllerText(_titleController, entry.title);
    });
  }

  void _removeSaved(String videoId) {
    setState(() {
      _playlistMutated = true;
      _playlist = _playlist.where((e) => e.videoId != videoId).toList();
    });
    unawaited(_savePlaylist());
  }

  void _clearPlaylist() {
    setState(() {
      _playlistMutated = true;
      _playlist = <_SavedVideoEntry>[];
    });
    unawaited(_savePlaylist());
  }

  Future<void> _openExternal(String url) async {
    bool opened = false;
    try {
      opened = bodockWebOpenExternalUrl(url);
    } catch (err) {
      debugPrint(
        '[BodockVideoPlayerPanel] Failed to open external URL: ${BodockErrorSanitizer.sanitize(err)}',
      );
    }
    if (!opened) {
      var copied = false;
      try {
        await Clipboard.setData(ClipboardData(text: url));
        copied = true;
      } catch (err) {
        debugPrint(
          '[BodockVideoPlayerPanel] Failed to copy video URL: ${BodockErrorSanitizer.sanitize(err)}',
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            copied
                ? '영상 주소를 클립보드에 복사했습니다.'
                : '영상 주소를 열거나 복사하지 못했습니다. 주소를 직접 확인해 주세요.',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _activeVideo;
    return ListView(
      key: const Key('bodock_video_player_panel'),
      padding: const EdgeInsets.only(top: 24, bottom: 28),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: BodockSurfaceTokens.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(
                    Icons.play_circle_fill_rounded,
                    color: Color(0xFFE11D48),
                    size: 24,
                  ),
                  SizedBox(width: 8),
                  Text(
                    '영상 · 유튜브 보드',
                    style: BodockTextStyles.title,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      key: const Key('bodock_video_url_input'),
                      controller: _urlController,
                      onSubmitted: (_) => _playFromInput(),
                      style: const TextStyle(
                        color: BodockSurfaceTokens.textPrimary,
                        fontSize: 13.5,
                      ),
                      decoration: InputDecoration(
                        hintText:
                            'YouTube URL 입력 (예: https://youtu.be/... 또는 watch?v=...)',
                        hintStyle: const TextStyle(
                          color: BodockSurfaceTokens.textSecondary,
                          fontSize: 13,
                        ),
                        filled: true,
                        fillColor: BodockSurfaceTokens.surfaceAlt,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(
                            color: BodockSurfaceTokens.outline,
                          ),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const Key('bodock_video_play_button'),
                    onPressed: _playFromInput,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('재생'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('bodock_video_title_input'),
                controller: _titleController,
                style: const TextStyle(
                  color: BodockSurfaceTokens.textPrimary,
                  fontSize: 13,
                ),
                decoration: InputDecoration(
                  hintText: '수업 영상 제목 (선택 사항)',
                  hintStyle: const TextStyle(
                    color: BodockSurfaceTokens.textSecondary,
                    fontSize: 12.5,
                  ),
                  filled: true,
                  fillColor: BodockSurfaceTokens.surfaceAlt,
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(
                      color: BodockSurfaceTokens.outline,
                    ),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
              ),
              if (_validationError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _validationError!,
                  key: const Key('bodock_video_validation_error'),
                  style: const TextStyle(
                    color: BodockSurfaceTokens.danger,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: active == null
                      ? Container(
                          key: const Key('bodock_video_empty_player'),
                          color: BodockSurfaceTokens.surfaceAlt,
                          padding: const EdgeInsets.all(20),
                          child: const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.ondemand_video_rounded,
                                  size: 42,
                                  color: BodockSurfaceTokens.textSecondary,
                                ),
                                SizedBox(height: 10),
                                Text(
                                  '재생할 YouTube 영상 링크를 입력해 주세요',
                                  style: TextStyle(
                                    color: BodockSurfaceTokens.textPrimary,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                SizedBox(height: 4),
                                Text(
                                  'youtube.com/watch, youtu.be, shorts 링크를 지원합니다.',
                                  style: TextStyle(
                                    color: BodockSurfaceTokens.textSecondary,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : kIsWeb
                          ? bodockWebEmbedIframe(
                              active.embedUrl,
                              'videodock_${active.videoId}',
                              appendEmbed: false,
                            )
                          : Container(
                              key: const Key('bodock_video_active_fallback'),
                              color: const Color(0xFF0A0D14),
                              padding: const EdgeInsets.all(20),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.smart_display_rounded,
                                      size: 44,
                                      color: Color(0xFFE11D48),
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      _activeTitle,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '영상 ID: ${active.videoId}',
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    FilledButton.icon(
                                      onPressed: () =>
                                          _openExternal(active.watchUrl),
                                      icon: const Icon(
                                        Icons.open_in_new_rounded,
                                        size: 16,
                                      ),
                                      label: const Text('YouTube에서 열기'),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                ),
              ),
              if (active != null) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _activeTitle,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: BodockSurfaceTokens.textPrimary,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => _openExternal(active.watchUrl),
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text('새 탭'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: BodockSurfaceTokens.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: BodockSurfaceTokens.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '최근 재생 목록 (${_playlist.length})',
                    style: BodockTextStyles.sectionTitle,
                  ),
                  if (_playlist.isNotEmpty)
                    TextButton(
                      key: const Key('bodock_video_clear_all'),
                      onPressed: _clearPlaylist,
                      child: const Text('전체 비우기'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (_playlist.isEmpty)
                const Text(
                  '저장된 수업 영상이 없습니다. 위에서 YouTube URL을 입력해 재생하면 자동으로 저장됩니다.',
                  style: TextStyle(
                    color: BodockSurfaceTokens.textSecondary,
                    fontSize: 13,
                  ),
                )
              else
                Column(
                  children: [
                    for (final entry in _playlist)
                      Material(
                        color: Colors.transparent,
                        child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.play_circle_outline_rounded,
                          color: Color(0xFFE11D48),
                        ),
                        title: Text(
                          entry.title,
                          style: const TextStyle(
                            color: BodockSurfaceTokens.textPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          entry.watchUrl,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: BodockSurfaceTokens.textSecondary,
                            fontSize: 11.5,
                          ),
                        ),
                        trailing: IconButton(
                          key: Key('bodock_video_remove_${entry.videoId}'),
                          tooltip: '목록에서 제거',
                          onPressed: () => _removeSaved(entry.videoId),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: BodockSurfaceTokens.textSecondary,
                          ),
                        ),
                        onTap: () => _selectSaved(entry),
                      ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}
