# What CueFlow needs from mpv. auto_features=disabled turns every optional part off; only these come back.
# Gone with it: the mpv program, Lua and JavaScript, on-screen controls, Wayland, writing screenshots, …
MPV_FEATURES=(
  -Dauto_features=disabled -Dcplayer=false -Dlibmpv=true -Dgpl=true -Dbuild-date=false -Dlua=disabled
  -Dvector=enabled -Dzlib=enabled -Diconv=enabled
  -Dplain-gl=enabled -Dcuda-hwaccel=enabled -Dcuda-interop=enabled
  -D{dvdnav,dvda,libbluray}=enabled
  # HDR pictures become right for an ordinary screen in the filter "gpu". On Windows that one needs Vulkan.
  -Dvulkan=enabled
)
case $PLATFORM in
  # The picture goes through Compose or an X11 window. No VDPAU: only NVIDIA's own driver still has it (Mesa dropped it
  # in 25.3), and there NVDEC does the same.
  linux) MPV_FEATURES+=(-D{alsa,pulse,pipewire,x11,egl,egl-x11,vaapi,vaapi-drm,vaapi-x11}=enabled) ;;
  windows) MPV_FEATURES+=(-D{wasapi,gl-win32,win32-threads,d3d-hwaccel,d3d9-hwaccel,amf,vaapi,vaapi-win32}=enabled) ;;
esac
