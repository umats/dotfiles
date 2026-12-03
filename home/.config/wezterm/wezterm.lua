-- See https://wezfurlong.org/wezterm/

local wezterm = require 'wezterm'
local config = wezterm.config_builder and wezterm.config_builder() or {}

config.colors = {
  background = "#1a1b26",
  foreground = "#c0caf5",
}
config.font = wezterm.font_with_fallback({ "JetBrainsMono Nerd Font Mono", "JetBrains Mono" })
config.harfbuzz_features = { "calt=0", "clig=0", "liga=0" }
config.font_size = 11.0
config.hide_tab_bar_if_only_one_tab = true
config.window_padding = { bottom = 4, left = 4, right = 4, top = 4 }

if wezterm.target_triple:find('windows') then
  -- WSL distros are listed automatically; right-click the + button for the launcher.
  config.wsl_domains = wezterm.default_wsl_domains()
  -- WezTerm won't start if default_domain doesn't exist, so pick the first installed of these (NixOS on oozora, toho on ishizaki).
  local installed = {}
  for _, d in ipairs(config.wsl_domains) do installed[d.name] = true end
  for _, name in ipairs({ 'NixOS', 'toho' }) do
    if installed['WSL:' .. name] then config.default_domain = 'WSL:' .. name break end
  end
  -- Pinned at the top of the launcher (right-click +), in this order.
  config.launch_menu = {}
  for _, name in ipairs({ 'NixOS', 'NixOSLGT', 'toho' }) do
    for _, d in ipairs(config.wsl_domains) do
      if d.name == 'WSL:' .. name then
        table.insert(config.launch_menu, { label = name, domain = { DomainName = d.name } })
      end
    end
  end
  table.insert(config.launch_menu, { label = 'Git Bash', args = { 'C:/Program Files/Git/bin/bash.exe', '-l', '-i' }, domain = { DomainName = 'local' } })
  table.insert(config.launch_menu, { label = 'PowerShell', args = { 'powershell.exe', '-NoLogo' }, domain = { DomainName = 'local' } })
  -- Ctrl+Alt+<n> opens the n-th pinned shell in a new tab (follows the menu order).
  config.keys = {}
  for i, item in ipairs(config.launch_menu) do
    table.insert(config.keys, { key = tostring(i), mods = 'CTRL|ALT', action = wezterm.action.SpawnCommandInNewTab(item) })
  end
  -- Keep the tab bar (and its + button) visible from the first tab.
  config.hide_tab_bar_if_only_one_tab = false
  config.tab_max_width = 40

  -- ssh options that take a value (the host is the first other argument); shortcut: combined flags like -vp 22 are not split
  local ssh_opt_arg = {}
  for o in ('bcDEeFIiJLlmOoPpQRSWwB'):gmatch('.') do ssh_opt_arg['-' .. o] = true end

  local function ssh_host(pane_id)
    local ok, info = pcall(function() return wezterm.mux.get_pane(pane_id):get_foreground_process_info() end)
    if not ok or not info then return nil end
    local skip = false
    for i = 2, #info.argv do
      local a = info.argv[i]
      if skip then skip = false
      elseif ssh_opt_arg[a] then skip = true
      elseif a:sub(1, 1) ~= '-' then return a end
    end
  end

  -- Shell kind in front of the title: WSL:<distro>, SSH:<host>, PowerShell, Git Bash, ...
  wezterm.on('format-tab-title', function(tab)
    local pane = tab.active_pane
    local kind = pane.domain_name
    if kind == 'local' then
      local path = (pane.foreground_process_name or ''):gsub('\\', '/')
      local exe = (path:match('([^/]+)$') or ''):lower():gsub('%.exe$', '')
      if exe == 'powershell' or exe == 'pwsh' then kind = 'PowerShell'
      elseif (exe == 'bash' or exe == 'sh') and path:lower():find('/git/') then kind = 'Git Bash'
      elseif exe == 'ssh' then kind = 'SSH:' .. (ssh_host(pane.pane_id) or '?')
      -- shortcut: other programs (vim, git while the prompt runs it) show their own name, map more here if wanted
      elseif exe ~= '' then kind = exe end
    end
    local title = tab.tab_title ~= '' and tab.tab_title or pane.title
    if title:lower():find('%.exe$') then title = '' end -- the initial title is just the program path
    return ' ' .. (tab.tab_index + 1) .. ': ' .. kind .. (title ~= '' and ' ' .. title or '') .. ' '
  end)
end

return config
