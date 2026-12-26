# What CueFlow needs from mpv. auto_features=disabled turns every optional part off; only these come back.
# Gone with it: the mpv program, Lua and JavaScript, on-screen controls, disc support, Vulkan, Wayland, screenshots, …
MPV_FEATURES=(
  -Dauto_features=disabled -Dcplayer=false -Dlibmpv=true -Dgpl=true -Dbuild-date=false -Dlua=disabled
  -Dvector=enabled -Dzlib=enabled -Diconv=enabled
  -Dplain-gl=enabled -Dcuda-hwaccel=enabled -Dcuda-interop=enabled
)
case $PLATFORM in
  # Sound goes through PulseAudio (which PipeWire answers too) or ALSA; the picture through Compose or an X11 window.
  linux) MPV_FEATURES+=(-D{alsa,pulse,x11,egl,egl-x11,vaapi,vaapi-drm,vaapi-x11}=enabled) ;;
  windows) MPV_FEATURES+=(-D{wasapi,gl-win32,win32-threads,d3d-hwaccel,d3d9-hwaccel}=enabled) ;;
esac
