-- See https://wezfurlong.org/wezterm/

local wezterm = require 'wezterm'
local config = wezterm.config_builder and wezterm.config_builder() or {}

config.colors = {
  background = "#1a1b26",
  foreground = "#c0caf5",
}
config.font = wezterm.font("JetBrains Mono")
config.harfbuzz_features = { "calt=0", "clig=0", "liga=0" }
config.font_size = 11.0
config.hide_tab_bar_if_only_one_tab = true
config.window_padding = { bottom = 4, left = 4, right = 4, top = 4 }

if wezterm.target_triple:find('windows') then
  -- WSL distros are listed automatically; right-click the + button for the launcher.
  config.wsl_domains = wezterm.default_wsl_domains()
  -- WezTerm won't start if default_domain doesn't exist, so only pick NixOS where it's installed.
  for _, d in ipairs(config.wsl_domains) do
    if d.name == 'WSL:NixOS' then config.default_domain = d.name end
  end
  config.launch_menu = {
    { label = 'PowerShell', args = { 'powershell.exe', '-NoLogo' }, domain = { DomainName = 'local' } },
    { label = 'Git Bash', args = { 'C:/Program Files/Git/bin/bash.exe', '-l', '-i' }, domain = { DomainName = 'local' } },
  }
end

return config
