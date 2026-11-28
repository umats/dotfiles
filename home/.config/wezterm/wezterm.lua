-- See https://wezfurlong.org/wezterm/

local wezterm = require 'wezterm'
local config = wezterm.config_builder and wezterm.config_builder() or {}

config.colors = {
  background = "#1a1b26",
  foreground = "#c0caf5",
}
config.font = wezterm.font("MesloLGS Nerd Font")
config.font_size = 11.0
config.hide_tab_bar_if_only_one_tab = true
config.window_padding = { bottom = 4, left = 4, right = 4, top = 4 }

return config
