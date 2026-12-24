import 'dart:async';
import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:on_audio_query/on_audio_query.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _accent = Color(0xFFB6F36B);
const _background = Color(0xFF10120F);
const _surface = Color(0xFF1A1D18);
const _muted = Color(0xFF9A9F95);

late MusicAudioHandler audioHandler;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.music());
  audioHandler = await AudioService.init<MusicAudioHandler>(
    builder: MusicAudioHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.example.music_player.playback',
      androidNotificationChannelName: 'تشغيل الموسيقى',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );
  runApp(const MusicPlayerApp());
}

class MusicAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player = AudioPlayer();
  List<SongModel> _songs = [];

  MusicAudioHandler() {
    _player.playbackEventStream.listen(
      (_) => _broadcastState(),
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('تعذّر تشغيل الملف الصوتي: $error');
      },
    );
    _player.currentIndexStream.listen((index) {
      if (index != null && index >= 0 && index < queue.value.length) {
        mediaItem.add(queue.value[index]);
      }
      _broadcastState();
    });
    _player.playerStateStream.listen((_) => _broadcastState());
  }

  Future<void> setSongs(List<SongModel> songs) async {
    _songs = List<SongModel>.unmodifiable(songs);
    final items = songs.map(_mediaItemForSong).toList(growable: false);
    queue.add(items);
    if (songs.isEmpty) {
      await _player.stop();
      mediaItem.add(null);
      return;
    }
    await _player.setAudioSource(
      ConcatenatingAudioSource(
        children: songs
            .map((song) => AudioSource.uri(Uri.file(song.data)))
            .toList(growable: false),
      ),
    );
  }

  MediaItem _mediaItemForSong(SongModel song) => MediaItem(
        id: song.data,
        title: song.title,
        artist: _artistName(song.artist),
        album: song.album ?? 'ملف صوتي',
        duration: Duration(milliseconds: song.duration ?? 0),
        extras: {'artworkId': song.id},
      );

  Future<void> playSong(int index) async {
    if (index < 0 || index >= _songs.length) return;
    await _player.seek(Duration.zero, index: index);
    await _player.play();
  }

  Future<void> toggleShuffle() async {
    if (_player.shuffleModeEnabled) {
      await _player.setShuffleModeEnabled(false);
    } else {
      await _player.shuffle();
      await _player.setShuffleModeEnabled(true);
    }
    _broadcastState();
  }

  Future<void> cycleRepeat() async {
    final nextMode = switch (_player.loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    };
    await _player.setLoopMode(nextMode);
    _broadcastState();
  }

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToNext() async {
    if (_player.hasNext) await _player.seekToNext();
  }

  @override
  Future<void> skipToPrevious() async {
    if (_player.hasPrevious) {
      await _player.seekToPrevious();
    } else if (_player.currentIndex != null) {
      await _player.seek(Duration.zero);
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    await _player.setLoopMode(switch (repeatMode) {
      AudioServiceRepeatMode.one => LoopMode.one,
      AudioServiceRepeatMode.all => LoopMode.all,
      _ => LoopMode.off,
    });
    _broadcastState();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    await _player.setShuffleModeEnabled(
      shuffleMode == AudioServiceShuffleMode.all,
    );
    _broadcastState();
  }

  void _broadcastState() {
    final playerState = _player.playerState;
    playbackState.add(
      PlaybackState(
        controls: [
          MediaControl.skipToPrevious,
          if (playerState.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
        ],
        androidCompactActionIndices: const [0, 1, 2],
        systemActions: const {MediaAction.seek},
        processingState: switch (playerState.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playerState.playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _player.currentIndex,
        repeatMode: switch (_player.loopMode) {
          LoopMode.one => AudioServiceRepeatMode.one,
          LoopMode.all => AudioServiceRepeatMode.all,
          LoopMode.off => AudioServiceRepeatMode.none,
        },
        shuffleMode: _player.shuffleModeEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }
}

String _artistName(String? artist) =>
    artist == null || artist.isEmpty || artist == '<unknown>'
        ? 'فنان غير معروف'
        : artist;

class MusicPlayerApp extends StatelessWidget {
  const MusicPlayerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'مشغل أغاني',
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: _background,
          colorScheme: const ColorScheme.dark(
            primary: _accent,
            secondary: _accent,
            surface: _surface,
          ),
          fontFamily: 'sans-serif',
          useMaterial3: true,
          sliderTheme: const SliderThemeData(
            activeTrackColor: _accent,
            thumbColor: _accent,
            inactiveTrackColor: Color(0xFF41463C),
          ),
          navigationBarTheme: const NavigationBarThemeData(
            backgroundColor: _surface,
            indicatorColor: Color(0xFF333D28),
            labelTextStyle: WidgetStatePropertyAll(
              TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        builder: (context, child) => Directionality(
          textDirection: TextDirection.rtl,
          child: child!,
        ),
        home: const LibraryScreen(),
      );
}

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  final OnAudioQuery _audioQuery = OnAudioQuery();
  List<SongModel> _songs = [];
  Set<String> _favorites = {};
  Map<String, List<String>> _playlists = {};
  int _selectedTab = 0;
  bool _loading = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _loadLibrary();
  }

  Future<void> _loadLibrary() async {
    final preferences = await SharedPreferences.getInstance();
    final sdk = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
    final permission = sdk >= 33 ? Permission.audio : Permission.storage;
    final status = await permission.request();
    if (!status.isGranted) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = status.isPermanentlyDenied
            ? 'اسمح بالوصول إلى الموسيقى من إعدادات التطبيق.'
            : 'نحتاج إذن الوصول إلى ملفات الموسيقى لعرض أغانيك.';
      });
      return;
    }
    if (sdk >= 33) await Permission.notification.request();

    try {
      final songs = await _audioQuery.querySongs(
        sortType: SongSortType.TITLE,
        orderType: OrderType.ASC_OR_SMALLER,
        uriType: UriType.EXTERNAL,
      );
      if (!mounted) return;
      setState(() {
        _songs = songs;
        _favorites = (preferences.getStringList('favorites') ?? []).toSet();
        _playlists = _decodePlaylists(preferences.getString('playlists'));
        _loading = false;
        _message = songs.isEmpty ? 'لا توجد ملفات موسيقية على هذا الجهاز.' : null;
      });
      await audioHandler.setSongs(songs);
    } catch (error) {
      debugPrint('تعذّر تحميل مكتبة الموسيقى: $error');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = 'تعذّر قراءة الأغاني. تحقق من الإذن وحاول مرة أخرى.';
      });
    }
  }

  Map<String, List<String>> _decodePlaylists(String? saved) {
    if (saved == null) return {};
    try {
      final decoded = jsonDecode(saved) as Map<String, dynamic>;
      return decoded.map(
        (name, paths) => MapEntry(name, List<String>.from(paths as List)),
      );
    } on FormatException {
      return {};
    } on TypeError {
      return {};
    }
  }

  Future<void> _toggleFavorite(SongModel song) async {
    setState(() {
      if (!_favorites.add(song.data)) _favorites.remove(song.data);
    });
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList('favorites', _favorites.toList());
  }

  Future<void> _createPlaylist() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: _surface,
        title: const Text('قائمة تشغيل جديدة'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(hintText: 'اسم القائمة'),
          onSubmitted: (value) => Navigator.pop(context, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('إنشاء'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    if (_playlists.containsKey(name)) {
      _showMessage('توجد قائمة بهذا الاسم بالفعل.');
      return;
    }
    setState(() => _playlists[name] = []);
    await _savePlaylists();
  }

  Future<void> _addToPlaylist(SongModel song, String playlist) async {
    final songs = _playlists[playlist]!;
    if (songs.contains(song.data)) {
      _showMessage('الأغنية موجودة بالفعل في «$playlist».');
      return;
    }
    setState(() => songs.add(song.data));
    await _savePlaylists();
    _showMessage('أُضيفت الأغنية إلى «$playlist».');
  }

  Future<void> _deletePlaylist(String name) async {
    setState(() => _playlists.remove(name));
    await _savePlaylists();
  }

  Future<void> _savePlaylists() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('playlists', jsonEncode(_playlists));
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  void _playSong(SongModel song) {
    final index = _songs.indexWhere((item) => item.data == song.data);
    if (index >= 0) unawaited(audioHandler.playSong(index));
    setState(() => _selectedTab = 3);
  }

  @override
  Widget build(BuildContext context) {
    final titles = ['الأغاني', 'المفضلة', 'قوائم التشغيل', 'المشغّل'];
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(titles[_selectedTab],
                style: const TextStyle(fontWeight: FontWeight.bold)),
            if (_selectedTab == 0)
              Text(
                '${_songs.length} أغنية على جهازك',
                style: const TextStyle(fontSize: 12, color: _muted),
              ),
          ],
        ),
        actions: [
          if (_selectedTab == 2)
            IconButton(
              tooltip: 'إنشاء قائمة تشغيل',
              onPressed: _createPlaylist,
              icon: const Icon(Icons.add_rounded),
            ),
          if (_message != null && !_loading)
            IconButton(
              tooltip: 'إعادة المحاولة',
              onPressed: _loadLibrary,
              icon: const Icon(Icons.refresh_rounded),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _accent))
          : _message != null && _songs.isEmpty
              ? _emptyState()
              : IndexedStack(
                  index: _selectedTab,
                  children: [
                    _songList(_songs),
                    _songList(
                      _songs
                          .where((song) => _favorites.contains(song.data))
                          .toList(),
                    ),
                    _playlistList(),
                    const NowPlayingScreen(),
                  ],
                ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: (index) =>
            setState(() => _selectedTab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.library_music_outlined),
            selectedIcon: Icon(Icons.library_music),
            label: 'الأغاني',
          ),
          NavigationDestination(
            icon: Icon(Icons.favorite_border),
            selectedIcon: Icon(Icons.favorite),
            label: 'المفضلة',
          ),
          NavigationDestination(
            icon: Icon(Icons.queue_music),
            selectedIcon: Icon(Icons.queue_music_rounded),
            label: 'القوائم',
          ),
          NavigationDestination(
            icon: Icon(Icons.graphic_eq),
            selectedIcon: Icon(Icons.equalizer),
            label: 'المشغّل',
          ),
        ],
      ),
    );
  }

  Widget _emptyState() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _message!.startsWith('لا توجد')
                    ? Icons.music_off_rounded
                    : Icons.folder_off_outlined,
                size: 64,
                color: _accent,
              ),
              const SizedBox(height: 20),
              Text(
                _message!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: _muted, fontSize: 16),
              ),
              const SizedBox(height: 20),
              if (!_message!.startsWith('لا توجد'))
                FilledButton.icon(
                  onPressed: _message!.contains('إعدادات')
                      ? openAppSettings
                      : _loadLibrary,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(
                    _message!.contains('إعدادات')
                        ? 'فتح إعدادات التطبيق'
                        : 'السماح بعرض الأغاني',
                  ),
                ),
            ],
          ),
        ),
      );

  Widget _songList(List<SongModel> songs) {
    if (songs.isEmpty) {
      return _emptyListMessage(
        _selectedTab == 1 ? 'أضف أغانيك المفضلة بالضغط على القلب.' : 'لا توجد أغانٍ هنا بعد.',
        Icons.music_note_outlined,
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: songs.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final song = songs[index];
        return Material(
          color: _surface,
          borderRadius: BorderRadius.circular(16),
          child: ListTile(
            onTap: () => _playSong(song),
            leading: _AlbumArt(artworkId: song.id, size: 48),
            title: Text(
              song.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              _artistName(song.artist),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _muted),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: _favorites.contains(song.data)
                      ? 'إزالة من المفضلة'
                      : 'أضف إلى المفضلة',
                  onPressed: () => _toggleFavorite(song),
                  icon: Icon(
                    _favorites.contains(song.data)
                        ? Icons.favorite
                        : Icons.favorite_border,
                    color: _favorites.contains(song.data) ? _accent : _muted,
                  ),
                ),
                if (_playlists.isNotEmpty)
                  PopupMenuButton<String>(
                    tooltip: 'إضافة إلى قائمة تشغيل',
                    icon: const Icon(Icons.more_vert, color: _muted),
                    onSelected: (name) => _addToPlaylist(song, name),
                    itemBuilder: (_) => _playlists.keys
                        .map((name) =>
                            PopupMenuItem(value: name, child: Text(name)))
                        .toList(),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _playlistList() {
    if (_playlists.isEmpty) {
      return _emptyListMessage(
        'أنشئ قائمة تشغيل واجمع فيها أغانيك.',
        Icons.queue_music_outlined,
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: _playlists.entries.map((entry) {
        final songs = _songs
            .where((song) => entry.value.contains(song.data))
            .toList();
        return Card(
          color: _surface,
          child: ExpansionTile(
            leading: const CircleAvatar(
              backgroundColor: Color(0xFF303B27),
              child: Icon(Icons.queue_music, color: _accent),
            ),
            title: Text(entry.key),
            subtitle: Text('${songs.length} أغنية'),
            trailing: IconButton(
              tooltip: 'حذف القائمة',
              onPressed: () => _deletePlaylist(entry.key),
              icon: const Icon(Icons.delete_outline, color: _muted),
            ),
            children: songs.isEmpty
                ? [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 0, 20, 18),
                      child: Text(
                        'أضف أغاني من قائمة الأغاني.',
                        style: TextStyle(color: _muted),
                      ),
                    ),
                  ]
                : songs
                    .map(
                      (song) => ListTile(
                        leading: _AlbumArt(artworkId: song.id, size: 38),
                        title: Text(song.title),
                        subtitle: Text(_artistName(song.artist)),
                        trailing: IconButton(
                          tooltip: 'إزالة من القائمة',
                          onPressed: () => _removeFromPlaylist(entry.key, song),
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        onTap: () => _playSong(song),
                      ),
                    )
                    .toList(),
          ),
        );
      }).toList(),
    );
  }

  Widget _emptyListMessage(String message, IconData icon) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: _muted),
            const SizedBox(height: 16),
            Text(message, style: const TextStyle(color: _muted)),
            if (_selectedTab == 2)
              TextButton.icon(
                onPressed: _createPlaylist,
                icon: const Icon(Icons.add),
                label: const Text('إنشاء قائمة'),
              ),
          ],
        ),
      );

  Future<void> _removeFromPlaylist(String playlist, SongModel song) async {
    setState(() => _playlists[playlist]!.remove(song.data));
    await _savePlaylists();
  }
}

class NowPlayingScreen extends StatelessWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context) => StreamBuilder<MediaItem?>(
        stream: audioHandler.mediaItem,
        builder: (context, snapshot) {
          final item = snapshot.data;
          if (item == null) {
            return const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.album_outlined, size: 76, color: _accent),
                  SizedBox(height: 20),
                  Text(
                    'اختر أغنية للبدء بالاستماع',
                    style: TextStyle(color: _muted, fontSize: 16),
                  ),
                ],
              ),
            );
          }
          return _PlayerControls(item: item);
        },
      );
}

class _PlayerControls extends StatefulWidget {
  const _PlayerControls({required this.item});

  final MediaItem item;

  @override
  State<_PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<_PlayerControls> {
  @override
  Widget build(BuildContext context) {
    final duration = widget.item.duration ?? Duration.zero;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 28, 28, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.maxHeight - 52,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _AlbumArt(
                artworkId: widget.item.extras?['artworkId'] as int? ?? -1,
                size: 260,
                radius: 28,
              ),
              const SizedBox(height: 32),
              Text(
                widget.item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                _artistName(widget.item.artist),
                style: const TextStyle(fontSize: 16, color: _muted),
              ),
              const SizedBox(height: 22),
              StreamBuilder<Duration>(
                stream: audioHandler.playbackState
                    .map((state) => state.updatePosition)
                    .distinct(),
                builder: (context, snapshot) {
                  final position = snapshot.data ?? Duration.zero;
                  final maxMs = duration.inMilliseconds.toDouble();
                  final value = maxMs <= 0
                      ? 0.0
                      : position.inMilliseconds
                          .toDouble()
                          .clamp(0.0, maxMs)
                          .toDouble();
                  return Column(
                    children: [
                      Slider(
                        value: value,
                        max: maxMs <= 0 ? 1.0 : maxMs,
                        onChanged: maxMs <= 0
                            ? null
                            : (milliseconds) => audioHandler.seek(
                                  Duration(milliseconds: milliseconds.round()),
                                ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(_formatDuration(position),
                                style: const TextStyle(color: _muted)),
                            Text(_formatDuration(duration),
                                style: const TextStyle(color: _muted)),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),
              StreamBuilder<PlaybackState>(
                stream: audioHandler.playbackState,
                builder: (context, snapshot) {
                  final state = snapshot.data;
                  final playing = state?.playing ?? false;
                  final shuffle =
                      state?.shuffleMode == AudioServiceShuffleMode.all;
                  final repeat = state?.repeatMode ?? AudioServiceRepeatMode.none;
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        tooltip: shuffle ? 'إيقاف العشوائي' : 'تشغيل العشوائي',
                        onPressed: audioHandler.toggleShuffle,
                        color: shuffle ? _accent : _muted,
                        icon: const Icon(Icons.shuffle_rounded, size: 25),
                      ),
                      IconButton(
                        tooltip: 'السابق',
                        onPressed: audioHandler.skipToPrevious,
                        icon: const Icon(Icons.skip_previous_rounded, size: 38),
                      ),
                      IconButton.filled(
                        tooltip: playing ? 'إيقاف مؤقت' : 'تشغيل',
                        onPressed:
                            playing ? audioHandler.pause : audioHandler.play,
                        iconSize: 34,
                        style: IconButton.styleFrom(
                          backgroundColor: _accent,
                          foregroundColor: _background,
                          fixedSize: const Size(72, 72),
                        ),
                        icon: Icon(playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded),
                      ),
                      IconButton(
                        tooltip: 'التالي',
                        onPressed: audioHandler.skipToNext,
                        icon: const Icon(Icons.skip_next_rounded, size: 38),
                      ),
                      IconButton(
                        tooltip: repeat == AudioServiceRepeatMode.none
                            ? 'تكرار الكل'
                            : repeat == AudioServiceRepeatMode.all
                                ? 'تكرار الأغنية'
                                : 'إيقاف التكرار',
                        onPressed: audioHandler.cycleRepeat,
                        color: repeat != AudioServiceRepeatMode.none
                            ? _accent
                            : _muted,
                        icon: Icon(
                          repeat == AudioServiceRepeatMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          size: 25,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AlbumArt extends StatelessWidget {
  const _AlbumArt({
    required this.artworkId,
    required this.size,
    this.radius = 14,
  });

  final int artworkId;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: QueryArtworkWidget(
          id: artworkId,
          type: ArtworkType.AUDIO,
          artworkWidth: size,
          artworkHeight: size,
          size: size.toInt(),
          artworkBorder: BorderRadius.zero,
          nullArtworkWidget: Container(
            width: size,
            height: size,
            color: const Color(0xFF303B27),
            child: Icon(
              Icons.music_note_rounded,
              size: size * 0.48,
              color: _accent,
            ),
          ),
        ),
      );
}

String _formatDuration(Duration duration) {
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  final hours = duration.inHours;
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}
