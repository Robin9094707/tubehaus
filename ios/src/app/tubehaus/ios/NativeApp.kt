package app.tubehaus.ios

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.Surface
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import app.tubehaus.engine.Channel
import app.tubehaus.engine.InnerTube
import app.tubehaus.engine.Item
import app.tubehaus.engine.Page
import app.tubehaus.engine.Playlist
import app.tubehaus.engine.Video
import app.tubehaus.engine.YouTube
import app.tubehaus.rec.Learn
import app.tubehaus.ui.*
import coil3.ImageLoader
import coil3.compose.setSingletonImageLoaderFactory
import coil3.disk.DiskCache
import coil3.request.crossfade
import app.tubehaus.engine.Sys
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import platform.UIKit.UIViewController

@Serializable
private data class Card(
    val id: String, val title: String, val kind: String, val subtitle: String = "", val image: String = "",
    val authorId: String = "", val short: Boolean = false,
)
@Serializable
private data class Cards(
    val items: List<Card>, val next: String? = null, val title: String = "", val subtitle: String = "", val image: String = "",
)
@Serializable
private data class Choice(val id: String, val title: String)
@Serializable
private data class NativeState(
    val root: String, val screen: String, val detail: String, val title: String, val depth: Int, val canBack: Boolean,
    val fullscreen: Boolean, val lang: String, val dark: Int, val night: Int, val person: String,
    val homeOff: Boolean, val kids: Boolean, val showShorts: Boolean, val showMusic: Boolean,
    val hideThumbs: Boolean, val hideRelated: Boolean, val rotateFull: Boolean, val subsFeedOff: Boolean, val subsHideAll: Boolean,
    val onboard: String, val needsTopics: Boolean, val subsGroup: String, val groups: List<Choice>,
    val channels: List<Card>, val lists: List<Choice>, val videos: List<Card>, val watch: Card?,
    val saved: Boolean, val liked: Boolean, val loading: Boolean, val error: String?, val errorAge: Boolean,
    val description: String, val related: List<Card>, val captions: Boolean, val hasCaptions: Boolean,
    val qualities: List<Int>, val quality: Int, val canPip: Boolean, val music: Boolean,
    val update: String?, val reminder: String?, val overlay: Boolean, val subscribed: Boolean,
)
@Serializable
private data class Transport(val playing: Boolean, val buffering: Boolean, val position: Long, val duration: Long)

private val nativeJson = Json { encodeDefaults = true }

private fun Item.card(): Card = when (this) {
    is Video -> Card(id, title, "video", author, thumb, channelId, short)
    is Channel -> Card(id, name, "channel", subsText, avatar)
    is Playlist -> Card(id, title, "playlist", author, thumb)
}
private fun Screen.key(): String = when (this) {
    Screen.Home -> "home"
    Screen.Shorts -> "shorts"
    Screen.Subs -> "subscriptions"
    Screen.Music -> "music"
    Screen.Library -> "library"
    Screen.Settings -> "settings"
    is Screen.Search -> "search"
    is Screen.Watch -> "watch"
    is Screen.Local -> "local"
    Screen.History -> "history"
    Screen.Downloads -> "downloads"
    is Screen.Channel -> "channel"
    is Screen.Playlist -> "playlist"
    is Screen.SettingsPage -> "settingsPage"
    is Screen.Topic -> "topic"
    is Screen.Album -> "album"
    is Screen.Artist -> "artist"
    Screen.NowPlaying -> "nowPlaying"
    Screen.ManageSubs -> "manage"
    Screen.Learned -> "learned"
    Screen.Stats -> "stats"
}
private fun Screen.detail(): String = when (this) {
    is Screen.Search -> query
    is Screen.Watch -> id
    is Screen.Local -> key
    is Screen.Channel -> id
    is Screen.Playlist -> id
    is Screen.SettingsPage -> key
    is Screen.Topic -> key
    is Screen.Album -> id
    is Screen.Artist -> id
    else -> ""
}

/** SwiftUI's connection to the existing player, library, and on-device settings. */
class NativeApp {
    private val app = startIosApp()
    private val store = app.store
    private val platform = app.platform as IosPlatform
    private val scope = app.scope
    private var browseJob: kotlinx.coroutines.Job? = null
    private val recentVideos = LinkedHashMap<String, Video>()

    init {
        app.fillSubInfo()
        app.sync.refreshSoon()
        app.whatsNewAfterUpdate()
        scope.launch {
            while (true) { app.checkForUpdates(); delay(3_600_000) }
        }
        scope.launch {
            store.settings.state.collect { s ->
                L.lang = s.lang.ifEmpty { "en" }
                InnerTube.hl = if (L.lang == "zh") "zh-CN" else L.lang
                InnerTube.gl = s.region.ifEmpty { platform.deviceRegion() }.uppercase()
                YouTube.force = s.playMethod
                app.player.setReadAhead(s.longBuffer)
                app.player.setBufferMb(s.bufferMb)
                app.player.setCaptionStyle(s.captionSize, s.captionBg, s.captionPos)
            }
        }
        scope.launch {
            snapshotFlow { app.current is Screen.Shorts }.collect { if (it) app.playback.close() }
        }
    }

    fun observe(onState: (String) -> Unit, onTransport: (String) -> Unit) {
        scope.launch {
            val playerOptions = app.player.state.map { listOf(it.captions, it.heights, it.height, it.error) }.distinctUntilChanged()
            val libraryChanges = combine(store.lib.state, store.taste.state) { _, _ -> Unit }
            combine(store.settings.state, libraryChanges, store.people.state, snapshotFlow { snapshot() },
                playerOptions) { _, _, _, _, _ -> snapshot() }.distinctUntilChanged().collect {
                onState(nativeJson.encodeToString(it))
            }
        }
        scope.launch {
            app.player.state.collect { s ->
                onTransport(nativeJson.encodeToString(Transport(s.playing, s.buffering, s.positionMs, s.durationMs)))
            }
        }
    }

    private fun snapshot(): NativeState {
        val s = store.settings.value
        val l = store.lib.value
        val people = store.people.value
        val c = app.current
        val pb = app.playback
        val st = app.player.state.value
        val video = pb.video
        val channel = pb.details
        val summary = video?.copy(
            title = channel?.title?.ifEmpty { video.title } ?: video.title,
            author = channel?.author?.ifEmpty { video.author } ?: video.author,
            channelId = channel?.channelId?.ifEmpty { video.channelId } ?: video.channelId,
        )
        val title = when (c) {
            is Screen.Channel -> c.name
            is Screen.Playlist -> c.title
            is Screen.Album -> c.title
            is Screen.Artist -> c.name
            is Screen.Topic -> tr(c.key)
            is Screen.Local -> when (c.key) { "wl" -> tr("Watch later"); "likes" -> tr("Liked videos"); else -> l.playlists[c.key]?.title.orEmpty() }
            else -> ""
        }
        val list = when (c) {
            Screen.History -> l.hist
            is Screen.Local -> when (c.key) { "wl" -> l.wl; "likes" -> l.likes; else -> l.playlists[c.key]?.items.orEmpty() }
            else -> emptyList()
        }
        val group = l.groups.firstOrNull { it.name == s.subsGroup } ?: l.groups.firstOrNull()?.takeIf { s.subsHideAll }
        val channels = l.subs.entries.filter { group == null || it.key in group.channels }
        return NativeState(
            app.stack.first().key(), c.key(), c.detail(), title, app.stack.size, app.canBack,
            app.fullscreen, s.lang, s.dark, s.nightTheme, people.current,
            s.homeOff, s.kids, !app.noShorts, !s.hideMusicTab, s.hideThumbs, s.hideRelated,
            s.rotateFull, s.subsFeedOff, s.subsHideAll,
            when {
                s.lang.isEmpty() -> "language"
                !s.welcomed && l.subs.isEmpty() -> "welcome"
                !app.whoAsked && people.askOnOpen && people.names.size > 1 -> "people"
                else -> ""
            },
            app.rec.needsTopics(), group?.name.orEmpty(), l.groups.map { Choice(it.name, it.name) },
            channels.sortedBy { it.value.name.lowercase() }.map { (id, sub) -> Card(id, sub.name.ifEmpty { id }, "channel", image = sub.thumb) },
            l.playlists.map { (id, list) -> Choice(id, list.title) }.sortedBy { it.title.lowercase() },
            list.map { it.video().card() }, summary?.card(),
            l.wl.any { it.id == video?.id }, l.likes.any { it.id == video?.id }, pb.loading, pb.error ?: st.error, pb.errorAge,
            pb.stream?.description.orEmpty(), (if (pb.queue.isNotEmpty()) pb.queue else channel?.related.orEmpty()).map { it.card() },
            st.captions != null, !pb.stream?.captions.isNullOrEmpty(), st.heights, st.height, platform.canPip, pb.song != null,
            app.update?.page, app.reminder, app.near.asking != null || app.whatsNew != null || app.chaptersOpen ||
                app.casting.picking || app.offline.asking != null || pb.soundOpen,
            c is Screen.Channel && c.id in l.subs,
        )
    }

    fun text(key: String): String = tr(key)
    fun go(screen: String, value: String) {
        val page = when (screen) {
            "home" -> if (store.settings.value.homeOff || store.settings.value.kids) Screen.Subs else Screen.Home
            "shorts" -> Screen.Shorts
            "subscriptions" -> Screen.Subs
            "library" -> Screen.Library
            "music" -> Screen.Music
            "search" -> Screen.Search(value)
            "settings" -> Screen.Settings
            "settingsPage" -> Screen.SettingsPage(value)
            "history" -> Screen.History
            "local" -> Screen.Local(value)
            "downloads" -> Screen.Downloads
            "manage" -> Screen.ManageSubs
            "topic" -> Screen.Topic(value)
            "stats" -> Screen.Stats
            "learned" -> Screen.Learned
            else -> return
        }
        if ((!app.noShorts || page != Screen.Shorts) && (!store.settings.value.kids || page != Screen.Music)) app.go(page)
    }
    fun back() { app.back() }
    fun selectGroup(id: String) { store.settings.update { it.copy(subsGroup = id) } }
    fun changeAppearance(mode: Int) { store.settings.update { it.copy(dark = mode) } }
    fun changeFlag(key: String, value: Boolean) {
        store.settings.update {
            when (key) {
                "shorts" -> it.copy(hideShorts = !value)
                "music" -> it.copy(hideMusicTab = !value)
                "home" -> it.copy(homeOff = !value)
                "thumbnails" -> it.copy(hideThumbs = !value)
                "rotate" -> it.copy(rotateFull = value)
                else -> it
            }
        }
    }
    fun languages(): String = nativeJson.encodeToString(LANGS.map { Choice(it.first, it.second) })
    fun topics(): String = nativeJson.encodeToString(app.rec.topics.map { Choice(it, tr(it)) })
    fun chooseTopics(topics: String) {
        val picked = topics.split(',').filter { it in app.rec.topics }
        if (picked.isNotEmpty()) {
            Learn.pickTopics(store, picked)
            app.rec.clearCache()
        }
    }
    fun setLanguage(lang: String) { store.settings.update { it.copy(lang = lang) } }
    fun welcome() { store.settings.update { it.copy(welcomed = true) } }
    fun importFiles() { importFile(app) { imported -> if (imported) welcome() } }
    fun clearReminder() { app.reminder = null }
    fun clearUpdate() { app.update = null }
    fun showUpdateNotes() { app.showWhatsNew() }

    fun openCard(id: String, title: String, subtitle: String, kind: String, authorId: String, short: Boolean) {
        when (kind) {
            "video" -> {
                val l = store.lib.value
                val saved = when (val current = app.current) {
                    Screen.History -> l.hist
                    is Screen.Local -> when (current.key) {
                        "wl" -> l.wl
                        "likes" -> l.likes
                        else -> l.playlists[current.key]?.items.orEmpty()
                    }
                    else -> emptyList()
                }.firstOrNull { it.id == id }?.video()
                val video = saved ?: recentVideos[id]
                    ?: app.playback.details?.related?.filterIsInstance<Video>()?.firstOrNull { it.id == id }
                    ?: Video(id, title, subtitle, authorId, short = short)
                app.watch(video)
            }
            "channel" -> app.go(Screen.Channel(id, title))
            "playlist" -> app.go(Screen.Playlist(id, title))
        }
    }

    fun browse(kind: String, query: String, filter: String, continuation: String, excluded: String,
               refresh: Boolean, done: (String?, String?) -> Unit) {
        browseJob?.cancel()
        browseJob = scope.launch {
            try {
                val skip = excluded.split(',').filter { it.isNotEmpty() }.toSet()
                var title = ""
                var subtitle = ""
                var image = ""
                val result = when (kind) {
                    "search" -> {
                        val f = YouTube.Filter.entries.firstOrNull { it.name == filter } ?: YouTube.Filter.ALL
                        if (continuation.isEmpty()) YouTube.search(query.trim(), f) else YouTube.searchMore(continuation)
                    }
                    "channel" -> if (continuation.isNotEmpty()) YouTube.browseMore(continuation) else {
                        val tab = YouTube.Tab.entries.firstOrNull { it.name == filter } ?: YouTube.Tab.VIDEOS
                        val channel = YouTube.channel(query, tab)
                        title = channel.name
                        subtitle = channel.subsText
                        image = channel.avatar
                        channel.items
                    }
                    "playlist" -> if (continuation.isNotEmpty()) YouTube.browseMore(continuation) else {
                        val list = YouTube.playlist(query)
                        title = list.title
                        subtitle = list.author
                        list.items
                    }
                    "subscriptions" -> {
                        val library = store.lib.value
                        val s = store.settings.value
                        val group = library.groups.firstOrNull { it.name == s.subsGroup }
                            ?: library.groups.firstOrNull()?.takeIf { s.subsHideAll }
                        val channels = group?.channels?.toSet() ?: library.subs.keys
                        Page(app.feed.all(refresh).filter { it.channelId in channels })
                    }
                    else -> {
                        if (refresh) app.rec.clearCache()
                        val items = if (kind == "discover") app.rec.discover(36, skip) else app.rec.home(36, skip)
                        Page(items, if (items.isEmpty()) null else "more")
                    }
                }
                val cards = result.items.filter { item ->
                    when (item) {
                        is Video -> (!app.noShorts || !item.short) && app.kidsAllow(item.channelId)
                        is Channel -> app.kidsAllow(item.id)
                        is Playlist -> !store.settings.value.kids
                    }
                }
                for (video in cards.filterIsInstance<Video>()) recentVideos[video.id] = video
                while (recentVideos.size > 600) recentVideos.remove(recentVideos.keys.first())
                done(nativeJson.encodeToString(Cards(cards.map { it.card() }, result.next, title, subtitle, image)), null)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                done(null, error.message ?: tr("Something went wrong"))
            }
        }
    }

    fun player(action: String, value: Int) {
        val pb = app.playback
        val player = app.player
        val st = player.state.value
        when (action) {
            "play" -> if (st.playing) player.pause() else player.play()
            "seek" -> player.seekTo(value.toLong().coerceAtLeast(0))
            "skip" -> player.seekTo((st.positionMs + value).coerceIn(0, st.durationMs.coerceAtLeast(0)))
            "speed" -> pb.setSpeed(value / 100f)
            "quality" -> player.setHeight(value)
            "fullscreen" -> app.setFull(!app.fullscreen)
            "next" -> pb.skipNext()
            "close" -> { pb.close(); if (app.current is Screen.Watch || app.current is Screen.NowPlaying) app.back(hooks = false) }
            "resume" -> pb.video?.let { app.go(if (pb.song != null) Screen.NowPlaying else Screen.Watch(it.id)) }
            "retry" -> pb.retry()
            "captions" -> toggleCaptions(app, st)
            "pip" -> platform.startPip()
            "download" -> pb.video?.let { app.offline.asking = it }
            "chapters" -> app.chaptersOpen = true
            "save", "like" -> pb.video?.let {
                val list = if (action == "save") "wl" else "likes"
                val items = if (action == "save") store.lib.value.wl else store.lib.value.likes
                store.setInList(list, it, items.none { v -> it.id == v.id })
            }
        }
    }

    fun cancelBrowse() { browseJob?.cancel() }
    fun createPlaylist(title: String) { title.trim().takeIf { it.isNotEmpty() }?.let { app.go(Screen.Local(store.newPlaylist(it, null))) } }
    fun subscription(id: String, title: String, image: String) { store.subscribe(id, title, image, !store.isSubbed(id)) }

    fun playerView(): UIViewController = androidx.compose.ui.window.ComposeUIViewController {
        app.player.View(Modifier.fillMaxSize())
    }

    fun featureView(force: String): UIViewController = iosContentController(app) {
        val s by store.settings.state.collectAsState()
        setSingletonImageLoaderFactory { context ->
            ImageLoader.Builder(context)
                .components { Sys.imageNetwork(this) }
                .diskCache { DiskCache.Builder().directory(platform.cacheDir / "images").maxSizeBytes(150L shl 20).build() }
                .crossfade(true)
                .build()
        }
        TubeTheme(s.dark, font = null, look = 0, night = s.nightTheme) {
            Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                BoxWithConstraints(Modifier.fillMaxSize()) {
                    CompositionLocalProvider(LocalCompact provides (maxWidth < 600.dp), LocalPlatform provides platform) {
                        key(s.lang, force, app.current) {
                            when (force) {
                                "people" -> WhoIsWatching(app, store.people.value)
                                "watch" -> WatchScreen(app)
                                "search" -> SearchScreen(app, (app.current as? Screen.Search)?.query.orEmpty())
                                "manageList" -> when (val c = app.current) {
                                    is Screen.Local -> LocalListScreen(app, c.key)
                                    Screen.History -> HistoryScreen(app)
                                    else -> Unit
                                }
                                else -> when (val c = app.current) {
                                    Screen.Shorts -> ShortsScreen(app)
                                    Screen.Music -> MusicScreen(app)
                                    Screen.NowPlaying -> NowPlayingScreen(app)
                                    Screen.Downloads -> DownloadsScreen(app)
                                    Screen.ManageSubs -> ManageSubsScreen(app)
                                    Screen.Settings -> SettingsScreen(app)
                                    Screen.Learned -> LearnedScreen(app)
                                    Screen.Stats -> StatsScreen(app)
                                    is Screen.SettingsPage -> SettingsPageScreen(app, c.key)
                                    is Screen.Topic -> TopicScreen(app, c.key)
                                    is Screen.Channel -> ChannelScreen(app, c.id, c.name)
                                    is Screen.Playlist -> PlaylistScreen(app, c.id, c.title)
                                    is Screen.Album -> AlbumScreen(app, c.id, c.title)
                                    is Screen.Artist -> ArtistScreen(app, c.id, c.name)
                                    is Screen.Local -> LocalListScreen(app, c.key)
                                    else -> Unit
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @OptIn(androidx.compose.ui.ExperimentalComposeUiApi::class)
    fun overlays(): UIViewController = androidx.compose.ui.window.ComposeUIViewController(configure = { opaque = false }) {
        val s by store.settings.state.collectAsState()
        TubeTheme(s.dark, look = 0, night = s.nightTheme) {
            CompositionLocalProvider(LocalPlatform provides platform) {
                NearbyAsk(app)
                AutoSaveRunner(app)
                app.whatsNew?.let { WhatsNewDialog(app, it) }
                if (app.chaptersOpen) ChaptersSheet(app) { app.chaptersOpen = false }
                if (app.casting.picking) CastDialog(app)
                app.offline.asking?.let { OfflineDialog(app, it) }
                if (app.playback.soundOpen) SoundDialog(app) { app.playback.soundOpen = false }
                Box(Modifier.fillMaxSize()) {
                    SnackbarHost(app.snackbar, Modifier.align(Alignment.BottomCenter))
                }
            }
        }
    }
}
