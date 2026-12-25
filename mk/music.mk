# Music, hyppuccin's own music player in the terminal. Its core is MUSIC_CORE: a song's
# tags, read with TagLib's C library (music/tags.vala binds it), the songs of a folder in
# album order with a cache of their tags (library.vala), one song playing on GStreamer's
# playbin (player.vala), Music on the session bus as an MPRIS player (mpris.vala), and
# what it remembers and a song's cover (state.vala), and your playlists, .m3u8 files in the
# music folder's Playlists folder (playlists.vala); which folder that is, tools/userdirs.vala
# says, as it does for Videos and Settings. music-core-test checks it, playing
# into a silent sink (fakesink) on a D-Bus bus of its own (tests/bus.conf).
MUSIC_CORE = tools/userdirs.vala tools/leadfile.vala tools/shortcuts.vala music/taglib.vapi music/tags.vala music/library.vala music/groups.vala music/playlists.vala music/player.vala music/mpris.vala music/state.vala
MUSIC_LIBS = $(GLIB) --pkg gstreamer-1.0 -X -ltag_c
# The app itself, bin/music (music/music.vala): the list, what plays and the keys, drawn
# with tools/tui.vala; its find and a playlist's name are Notes' one-line field
# (notes/field.vala on notes/text.vala), and a playlist goes to the one Trash
# (tools/trash.vala). music-test checks it end to end, in pseudo-terminals it opens
# (tests/pty.vala), with the same silent sink and its own bus.
MUSIC_APP = music/music.vala $(MUSIC_CORE) $(TUI) notes/text.vala notes/field.vala files/clip.vala tools/trash.vala
$(eval $(call program,music,$(sort $(MUSIC_APP)),$(MUSIC_LIBS)))

$(eval $(call checks,music-core-test,$(sort tests/music_core_test.vala $(MUSIC_CORE) $(DESKTOP_BASE)),$(MUSIC_LIBS)))
$(eval $(call checks,music-test,$(sort tests/music_test.vala tests/pty.vala music/taglib.vapi $(TUI)),$(GLIB) -X -ltag_c -X -D_GNU_SOURCE))
