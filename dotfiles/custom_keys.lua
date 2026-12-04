-- ════════════════════════════════════════════════════════════════════════════
-- custom_keys.lua — personalización de atajos de WezTerm (ranura de devcli)
--
-- wezterm.lua es idéntico en todas las máquinas y, al final (§9), carga este
-- fichero si existe en la misma carpeta. El contrato es mínimo: devolver una
-- tabla con una función apply(config). Aquí puedes poner TUS atajos.
--
-- Lo que trae devcli de serie son los atajos de fábrica de iTerm2, con los
-- mismos dedos en Windows y en macOS. Una sola tabla (abajo) dice qué hace
-- cada atajo y cómo llega en cada sistema:
--
--   • macOS (lo instala siempre bootstrap.sh; -k off lo deja de instalar):
--     Cmd es SUPER, así que cada atajo se asigna directamente (SUPER+tecla).
--     Sirve igual con un teclado de Mac que con uno de PC por Synergy si el
--     Alt de ese teclado llega al Mac como Cmd.
--   • Windows (bootstrap.ps1 -CustomKeys on): es la mitad WezTerm de la capa
--     «teclado de PC como un Mac», con Alt izquierdo en el papel de Cmd. La
--     otra mitad es el mapa de PowerToys Keyboard Manager,
--     custom_keys.powertoys.json. Dentro de WezTerm, PowerToys convierte
--     Cmd+tecla en F13–F24 o Shift+F13–F24 (teclas que el teclado no tiene)
--     y esta tabla da una acción a cada una. Así no chocan con los caracteres
--     de control (Cmd+C nunca envía SIGINT) ni con los CTRL+SHIFT de
--     wezterm.lua. Con PowerToys y sin este fichero, Cmd+C en WezTerm no hace
--     nada; con este fichero y sin PowerToys, nunca llega ninguna F13–F24.
--
-- Cómo personalizarlo:
--   • Edítalo a tu gusto. devcli recuerda lo que desplegó y, si lo cambias,
--     no lo vuelve a pisar (te avisa; force lo reescribe con copia).
--   • Para no usar nada, déjalo así:  return { apply = function() end }
--   • En Linux este módulo no hace nada.
--
-- Mapa completo y limitaciones: docs/teclado-mac.md en el repo de devcli.
-- ════════════════════════════════════════════════════════════════════════════

local wezterm = require 'wezterm'
local act = wezterm.action

local M = {}

-- Cmd+A: entra en modo copia con todo el historial seleccionado (Cmd+C lo
-- copia, Esc sale). No vale act.Multiple: pasa a cada acción el panel de
-- debajo y no la capa del modo copia que acaba de crear ActivateCopyMode,
-- así que los CopyMode no hacen nada (WezTerm 20240203). window:perform_action
-- sí la encuentra y espera a cada paso. ClearPattern quita la barra
-- «Search: …» que quedaría de una búsqueda anterior.
local select_all = wezterm.action_callback(function(window, pane)
  window:perform_action(act.ActivateCopyMode, pane)
  for _, step in ipairs {
    'ClearPattern',
    'MoveToScrollbackTop',
    { SetSelectionMode = 'Cell' },
    'MoveToScrollbackBottom',
    'MoveToEndOfLineContent',
  } do
    window:perform_action(act.CopyMode(step), pane)
  end
end)

-- ─── Igualado de paneles ───────────────────────────────────────────────────
--
-- WezTerm no trae una acción «igualar paneles», y cada panel sólo puede mover
-- su divisor más cercano en una dirección. Así que cada divisor se mueve a
-- través del panel que resulte controlarlo.
local AXES = {
  x = { pos = 'left', size = 'width', cross_pos = 'top', cross_size = 'height', grow = 'Right', shrink = 'Left' },
  y = { pos = 'top', size = 'height', cross_pos = 'left', cross_size = 'width', grow = 'Down', shrink = 'Up' },
}

-- Las columnas (eje x) o filas (eje y) alineadas con el panel, en orden.
local function tracks_for(tab, axis, pane_id)
  local info = tab:panes_with_info()
  local active
  for _, p in ipairs(info) do
    if p.pane:pane_id() == pane_id then active = p end
  end
  if not active then return nil end

  local by_key, tracks = {}, {}
  for _, p in ipairs(info) do
    local overlaps = p[axis.cross_pos] < active[axis.cross_pos] + active[axis.cross_size]
      and active[axis.cross_pos] < p[axis.cross_pos] + p[axis.cross_size]
    if overlaps then
      local key = p[axis.pos] .. ':' .. p[axis.size]
      if not by_key[key] then
        by_key[key] = { pos = p[axis.pos], size = p[axis.size], panes = {} }
        table.insert(tracks, by_key[key])
      end
      table.insert(by_key[key].panes, p.pane)
    end
  end
  table.sort(tracks, function(a, b) return a.pos < b.pos end)

  -- Las columnas que sólo se solapan en parte no tienen un tamaño común que igualar.
  for i = 2, #tracks do
    if tracks[i - 1].pos + tracks[i - 1].size + 1 ~= tracks[i].pos then return nil end
  end
  return tracks
end

local function divider_positions(tracks)
  local positions = {}
  for i = 1, #tracks - 1 do positions[i] = tracks[i].pos + tracks[i].size end
  return positions
end

-- Devuelve false si ningún panel controla este divisor. Pasa cuando sus dos
-- lados ya están divididos: WezTerm no ofrece forma de moverlo.
local function move_divider(window, tab, axis, pane_id, index, delta)
  local before = tracks_for(tab, axis, pane_id)
  if not before or not before[index + 1] then return false end
  local start = divider_positions(before)

  local candidates = {}
  for _, track in ipairs { before[index], before[index + 1] } do
    for _, pane in ipairs(track.panes) do table.insert(candidates, pane) end
  end
  for i, track in ipairs(before) do
    if i ~= index and i ~= index + 1 then
      for _, pane in ipairs(track.panes) do table.insert(candidates, pane) end
    end
  end

  local function adjust(pane, amount)
    pane:activate()
    local direction = amount > 0 and axis.grow or axis.shrink
    window:perform_action(act.AdjustPaneSize { direction, math.abs(amount) }, pane)
  end

  for _, pane in ipairs(candidates) do
    adjust(pane, delta)
    local after = tracks_for(tab, axis, pane_id)
    if not after or #after ~= #before then return false end
    local moved = divider_positions(after)
    if moved[index] ~= start[index] then return true end
    for i = 1, #start do
      if moved[i] ~= start[i] then
        adjust(pane, start[i] - moved[i]) -- este panel controla otro divisor: se deshace
        break
      end
    end
  end
  return false
end

-- Dónde debe quedar cada divisor para que las pistas entre dos divisores
-- fijos se repartan el espacio por igual.
local function divider_targets(tracks, fixed)
  local targets = {}
  local first = 1
  while first <= #tracks do
    local last = first
    while last < #tracks and not fixed[last] do last = last + 1 end
    local count = last - first + 1
    local origin = tracks[first].pos
    local total = tracks[last].pos + tracks[last].size - origin - (count - 1)
    local size, extra = math.floor(total / count), total % count
    for i = 1, count - 1 do
      targets[first + i - 1] = origin + i * size + math.min(i, extra) + (i - 1)
    end
    first = last + 1
  end
  return targets
end

local function equalize(window, tab, axis, pane_id)
  local fixed = {}
  -- Mover un divisor puede quedar limitado por su vecino: hace falta más de una pasada.
  for _ = 1, 8 do
    local tracks = tracks_for(tab, axis, pane_id)
    if not tracks or #tracks < 2 then return end
    local pending = false
    for i = 1, #tracks - 1 do
      local current = tracks_for(tab, axis, pane_id)
      if not current or #current ~= #tracks then return end
      local delta = (divider_targets(current, fixed)[i] or 0) - (current[i].pos + current[i].size)
      if not fixed[i] and delta ~= 0 then
        pending = true
        if not move_divider(window, tab, axis, pane_id, i, delta) then
          fixed[i] = true
        end
      end
    end
    if not pending then return end
  end
end

-- Un divisor con paneles divididos a ambos lados ya no se puede mover, así
-- que los divisores van a su sitio final mientras el panel activo sigue entero.
local function prepare_split(window, tab, axis, pane_id)
  local tracks = tracks_for(tab, axis, pane_id)
  if not tracks then return end
  local active_track
  for i, track in ipairs(tracks) do
    for _, pane in ipairs(track.panes) do
      if pane:pane_id() == pane_id then active_track = i end
    end
  end
  if not active_track then return end

  local count = #tracks + 1
  local origin = tracks[1].pos
  local total = tracks[#tracks].pos + tracks[#tracks].size - origin - (count - 1)
  local size, extra = math.floor(total / count), total % count
  for _ = 1, 3 do
    for i = 1, #tracks - 1 do
      local current = tracks_for(tab, axis, pane_id)
      if not current then return end
      local slot = i < active_track and i or i + 1
      local target = origin + slot * size + math.min(slot, extra) + (slot - 1)
      local delta = target - (current[i].pos + current[i].size)
      if delta ~= 0 then move_divider(window, tab, axis, pane_id, i, delta) end
    end
  end
end

-- Cmd+D y Cmd+Shift+D: divide y deja del mismo tamaño todas las columnas o
-- filas alineadas.
function M.split(window, pane, direction)
  local tab = window:active_tab()
  prepare_split(window, tab, AXES[direction], pane:pane_id())
  pane:activate()
  local split = direction == 'x' and act.SplitHorizontal { domain = 'CurrentPaneDomain' }
    or act.SplitVertical { domain = 'CurrentPaneDomain' }
  window:perform_action(split, pane)
  local new_pane = window:active_pane()
  equalize(window, tab, AXES[direction], new_pane:pane_id())
  new_pane:activate()
end

function M.split_equal(direction)
  return wezterm.action_callback(function(window, pane)
    M.split(window, pane, direction)
  end)
end

-- Cmd+W: WezTerm no avisa de cuándo se responde al «¿seguro?», así que se
-- vigila hasta 60 segundos a que desaparezca el panel y luego se igualan los
-- que quedan.
function M.close(window, pane)
  local tab = window:active_tab()
  local before = #tab:panes()
  window:perform_action(act.CloseCurrentPane { confirm = true }, pane)

  local tries = 0
  local function check()
    tries = tries + 1
    -- Cerrar el último panel elimina la pestaña o la ventana: no queda nada que igualar.
    local alive, count = pcall(function() return #tab:panes() end)
    if not alive or count == 0 then return end
    if count >= before then
      if tries < 240 then wezterm.time.call_after(0.25, check) end
      return
    end
    pcall(function()
      if window:active_tab():tab_id() ~= tab:tab_id() then return end
      local active = window:active_pane()
      equalize(window, tab, AXES.x, active:pane_id())
      equalize(window, tab, AXES.y, active:pane_id())
      active:activate()
    end)
  end
  wezterm.time.call_after(0.25, check)
end

-- ─── Tabla de atajos ───────────────────────────────────────────────────────
--
-- Cada fila es un atajo de iTerm2 y dice cómo llega en cada sistema:
--   win → la tecla que envía PowerToys (contrato con custom_keys.powertoys.json:
--         si añades una F aquí, añádela también en build-custom-keys.ps1).
--   mac → el atajo tal cual, con Cmd = SUPER y Option = ALT.
-- Una fila sin `mac` sólo existe en Windows.

local function key(k, mods) return { key = k, mods = mods } end

local clear_all = act.Multiple {
  act.ClearScrollback 'ScrollbackAndViewport',
  act.SendKey { key = 'L', mods = 'CTRL' },
}

local layer = {
  -- Cmd+C V T W N D Shift+D F K  (Windows: F13–F20, F23)
  { win = key 'F13', mac = key('c', 'SUPER'), action = act.CopyTo 'Clipboard' },
  { win = key 'F14', mac = key('v', 'SUPER'), action = act.PasteFrom 'Clipboard' },
  { win = key 'F15', mac = key('t', 'SUPER'), action = act.SpawnTab 'CurrentPaneDomain' },
  { win = key 'F16', mac = key('w', 'SUPER'), action = wezterm.action_callback(M.close) },
  { win = key 'F17', mac = key('n', 'SUPER'), action = act.SpawnWindow },
  { win = key 'F18', mac = key('d', 'SUPER'), action = M.split_equal('x') },
  { win = key 'F19', mac = key('d', 'SUPER|SHIFT'), action = M.split_equal('y') },
  { win = key 'F20', mac = key('f', 'SUPER'), action = act.Search 'CurrentSelectionOrEmptyString' },
  { win = key 'F23', mac = key('k', 'SUPER'), action = clear_all },
  -- El resto de Cmd+letra no hace nada, como en iTerm2 (en macOS, ver mac_unused).
  { win = key 'F24', action = act.Nop },

  -- Cmd+A Q, flechas, Cmd+Option+flechas, Cmd+[ y Cmd+]  (Windows: Shift+F13–F24)
  { win = key('F13', 'SHIFT'), mac = key('a', 'SUPER'), action = select_all },
  { win = key('F14', 'SHIFT'), mac = key('q', 'SUPER'), action = act.QuitApplication },
  { win = key('F15', 'SHIFT'), mac = key('LeftArrow', 'SUPER'), action = act.ActivateTabRelative(-1) },
  { win = key('F16', 'SHIFT'), mac = key('RightArrow', 'SUPER'), action = act.ActivateTabRelative(1) },
  { win = key('F17', 'SHIFT'), mac = key('UpArrow', 'SUPER'), action = act.ScrollByLine(-1) },
  { win = key('F18', 'SHIFT'), mac = key('DownArrow', 'SUPER'), action = act.ScrollByLine(1) },
  { win = key('F19', 'SHIFT'), mac = key('LeftArrow', 'SUPER|ALT'), action = act.ActivatePaneDirection 'Left' },
  { win = key('F20', 'SHIFT'), mac = key('RightArrow', 'SUPER|ALT'), action = act.ActivatePaneDirection 'Right' },
  { win = key('F21', 'SHIFT'), mac = key('UpArrow', 'SUPER|ALT'), action = act.ActivatePaneDirection 'Up' },
  { win = key('F22', 'SHIFT'), mac = key('DownArrow', 'SUPER|ALT'), action = act.ActivatePaneDirection 'Down' },
  -- Por posición: en el teclado español del Mac [ y ] se escriben con Option
  -- en las dos teclas a la derecha de la P, y según qué Option componga
  -- (CUSTOMIZE.MAC_OPTION_AS_META) el carácter cambiaría.
  { win = key('F23', 'SHIFT'), mac = key('phys:LeftBracket', 'SUPER|ALT'), action = act.ActivatePaneDirection 'Prev' },
  { win = key('F24', 'SHIFT'), mac = key('phys:RightBracket', 'SUPER|ALT'), action = act.ActivatePaneDirection 'Next' },

  -- En Windows llegan de PowerToys sin cambio (Cmd = Alt, Cmd+Control = Ctrl+Alt).
  { win = key('Enter', 'ALT'), mac = key('Enter', 'SUPER'), action = act.ToggleFullScreen },
  { win = key('Enter', 'ALT|SHIFT'), mac = key('Enter', 'SUPER|SHIFT'), action = act.TogglePaneZoomState },
  { win = key('LeftArrow', 'CTRL|ALT'), mac = key('LeftArrow', 'SUPER|CTRL'), action = act.AdjustPaneSize { 'Left', 3 } },
  { win = key('RightArrow', 'CTRL|ALT'), mac = key('RightArrow', 'SUPER|CTRL'), action = act.AdjustPaneSize { 'Right', 3 } },
  { win = key('UpArrow', 'CTRL|ALT'), mac = key('UpArrow', 'SUPER|CTRL'), action = act.AdjustPaneSize { 'Up', 3 } },
  { win = key('DownArrow', 'CTRL|ALT'), mac = key('DownArrow', 'SUPER|CTRL'), action = act.AdjustPaneSize { 'Down', 3 } },
  { win = key('Home', 'ALT'), mac = key('Home', 'SUPER'), action = act.ScrollToTop },
  { win = key('End', 'ALT'), mac = key('End', 'SUPER'), action = act.ScrollToBottom },
  { win = key('PageUp', 'ALT'), mac = key('PageUp', 'SUPER'), action = act.ScrollByPage(-1) },
  { win = key('PageDown', 'ALT'), mac = key('PageDown', 'SUPER'), action = act.ScrollByPage(1) },

  -- En Windows PowerToys los envía como Ctrl+tecla.
  { win = key('+', 'CTRL'), mac = key('+', 'SUPER'), action = act.IncreaseFontSize },
  { win = key('-', 'CTRL'), mac = key('-', 'SUPER'), action = act.DecreaseFontSize },
  { win = key('0', 'CTRL'), mac = key('0', 'SUPER'), action = act.ResetFontSize },
}

for i = 1, 9 do
  table.insert(layer, {
    win = key(tostring(i), 'CTRL'),
    mac = key(tostring(i), 'SUPER'),
    action = act.ActivateTab(i - 1),
  })
end

-- Cmd+G y Cmd+Shift+G sólo significan algo mientras se busca.
local search_layer = {
  { win = key 'F21', mac = key('g', 'SUPER'), action = act.CopyMode 'NextMatch' },
  { win = key 'F22', mac = key('g', 'SUPER|SHIFT'), action = act.CopyMode 'PriorMatch' },
}

-- Cmd+letra que en macOS se dejan como en cualquier app: ocultar y minimizar.
-- En Windows PowerToys los convierte en «minimizar» fuera de esta tabla.
local MAC_NATIVE = { h = true, m = true }

-- macOS: el equivalente de la F24 de Windows. Todo Cmd+letra y Cmd+Shift+letra
-- sin función en la tabla (salvo MAC_NATIVE) no hace nada, también los que
-- WezTerm trae de fábrica (Cmd+R recarga: usa CTRL+SHIFT+R).
local function mac_unused(bound)
  local out = {}
  local function nop(k, mods)
    if not bound[mods .. ' ' .. k] then
      table.insert(out, { key = k, mods = mods, action = act.Nop })
    end
  end
  for c = string.byte 'a', string.byte 'z' do
    local k = string.char(c)
    if not MAC_NATIVE[k] then nop(k, 'SUPER') end
    nop(k, 'SUPER|SHIFT')
  end
  nop(',', 'SUPER')
  return out
end

-- WezTerm en Windows (al menos hasta 20240203) sólo reconoce hasta F20: F21–F24
-- le llegan como código crudo (VK 132–135) y `key = 'F21'` nunca coincide.
-- Cada atajo con F21–F24 se duplica con su `raw:<VK>`; si una versión futura
-- las reconoce, la entrada original sigue valiendo.
local function with_raw_twins(list)
  local out = {}
  for _, binding in ipairs(list) do
    table.insert(out, binding)
    local n = tonumber(binding.key:match '^F(2[1-4])$')
    if n then
      local twin = {}
      for k, v in pairs(binding) do twin[k] = v end
      twin.key = 'raw:' .. (111 + n)  -- VK_F21 = 0x84 = 132
      table.insert(out, twin)
    end
  end
  return out
end

-- Los atajos de una tabla para un sistema ('win' o 'mac').
local function bindings_for(list, os_key)
  local out = {}
  for _, row in ipairs(list) do
    local k = row[os_key]
    if k then table.insert(out, { key = k.key, mods = k.mods, action = row.action }) end
  end
  return out
end

function M.apply(config)
  local os_key
  if wezterm.target_triple:find 'windows' then
    os_key = 'win'
  elseif wezterm.target_triple:find 'darwin' then
    os_key = 'mac'
  else
    return
  end

  local main, search = bindings_for(layer, os_key), bindings_for(search_layer, os_key)
  if os_key == 'win' then
    main, search = with_raw_twins(main), with_raw_twins(search)
  else
    local bound = {}
    for _, b in ipairs(main) do bound[(b.mods or '') .. ' ' .. b.key] = true end
    for _, b in ipairs(mac_unused(bound)) do table.insert(main, b) end
  end

  config.keys = config.keys or {}
  for _, binding in ipairs(main) do
    table.insert(config.keys, binding)
  end

  -- Si wezterm.lua ya define key_tables se respetan y sólo se amplía
  -- search_mode. Si no, se parte de las de fábrica, que sólo existen con GUI
  -- (wezterm.gui es nil en `wezterm cli` o en el servidor mux).
  local tables = config.key_tables
  if not tables then
    if not wezterm.gui then return end
    tables = wezterm.gui.default_key_tables()
  end
  tables.search_mode = tables.search_mode
    or (wezterm.gui and wezterm.gui.default_key_tables().search_mode)
    or {}
  for _, binding in ipairs(search) do
    table.insert(tables.search_mode, binding)
  end
  config.key_tables = tables
end

return M
