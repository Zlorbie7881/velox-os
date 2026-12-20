# VeloxOS global environment defaults (Wayland + ntsync)
export PROTON_USE_NTSYNC=1
export QT_QPA_PLATFORM="wayland;xcb"
export MOZ_ENABLE_WAYLAND=1
export ELECTRON_OZONE_PLATFORM_HINT=auto
export SDL_VIDEODRIVER="wayland,x11"
