-- Activa o quita el marco de TV y el shader CRT desde el propio Jellyfin Media Player:
-- rueda de ajustes del reproductor > Relación de aspecto.
--   force_4_3        -> tele antigua (marco + shader)
--   cualquier otra   -> imagen normal
--
-- JMP no deja añadir botones, pero ese menú escribe la propiedad
-- video-aspect-override de mpv, y aquí se observa. Al activar el filtro la
-- propiedad se cambia a la proporción real del marco (si no, saldría deformado);
-- como ese valor es distinto de los que pone JMP, volver a "Auto" se detecta.
--
-- El shader se elige en script-opts/crt-toggle.conf (shader=crt-lottes.glsl;
-- vacío = solo el marco). Lo escribe launcher.ps1.

local msg = require 'mp.msg'
local options = require 'mp.options'

local opts = { shader = 'crt-lottes.glsl' }
options.read_options(opts, 'crt-toggle')

local FRAME_W, FRAME_H = 1275, 832
local FRAME_ASPECT = FRAME_W / FRAME_H
local FRAME_PNG = mp.command_native({ 'expand-path', '~~/images/tv_frame.png' })

local wanted = false   -- lo que pide el menú
local applied = false  -- lo que hay puesto en el fichero actual
local reselect = nil   -- temporizador que retoma el vídeo al quitar el filtro

local function near(a, b) return math.abs(a - b) < 0.01 end

local function tracks()
    local video, frame
    for _, t in ipairs(mp.get_property_native('track-list', {})) do
        if t.type == 'video' then
            if t.external and (t['external-filename'] or ''):match('tv_frame%.png$') then
                frame = t.id
            elseif not t.albumart and not t.image and not video then
                video = t.id
            end
        end
    end
    return video, frame
end

-- El vídeo se dibuja 826x618 en 108,114: un par de píxeles más grande que el
-- hueco del marco (109,115 822x615) para que no quede junta visible.
local function graph(video, frame)
    return string.format(
        '[vid%d]scale=826:618:force_original_aspect_ratio=decrease,' ..
        'pad=826:618:(ow-iw)/2:(oh-ih)/2:color=black[v];' ..
        'color=c=black:s=%dx%d[bg];[bg][v]overlay=108:114[con];' ..
        '[con][vid%d]overlay=0:0,format=yuv420p[vo]',
        video, FRAME_W, FRAME_H, frame)
end

local function cancel_reselect()
    if reselect then reselect:kill() reselect = nil end
end

local function enable()
    cancel_reselect()
    local video, frame = tracks()
    if not video then return end  -- música o carátula: nada que enmarcar
    if not frame then
        mp.commandv('video-add', FRAME_PNG, 'auto')
        video, frame = tracks()
    end
    if not frame then
        msg.error('no se pudo cargar el marco: ' .. FRAME_PNG)
        return
    end
    local ok, err = mp.set_property('lavfi-complex', graph(video, frame))
    if not ok then
        msg.error('no se pudo activar el marco: ' .. tostring(err))
        mp.set_property_number('vid', video)
        return
    end
    applied = true
    if opts.shader ~= '' then
        mp.set_property_native('glsl-shaders', { '~~/shaders/' .. opts.shader })
    end
    mp.set_property_number('video-aspect-override', FRAME_ASPECT)
    msg.info('CRT activado')
end

local function disable()
    local video, frame = tracks()
    mp.set_property('lavfi-complex', '')
    mp.set_property_native('glsl-shaders', {})
    if frame then mp.commandv('video-remove', frame) end
    applied = false
    -- Retomar el vídeo en el acto deja la pantalla de JMP en blanco o en negro
    -- (mpv decodifica bien, pero no se pinta): hay que soltarlo un instante.
    mp.set_property('vid', 'no')
    if video then
        reselect = mp.add_timeout(0.5, function()
            reselect = nil
            mp.set_property_number('vid', video)
        end)
    end
    msg.info('CRT desactivado')
end

local loaded = false

local function sync()
    if not loaded then return end
    if wanted and not applied then enable()
    elseif not wanted and applied then disable() end
end

mp.observe_property('video-aspect-override', 'number', function(_, value)
    if not value or near(value, FRAME_ASPECT) then return end
    wanted = near(value, 4 / 3)
    if wanted and applied then
        -- JMP ha reaplicado sus ajustes: devolver la proporción del marco
        mp.set_property_number('video-aspect-override', FRAME_ASPECT)
    end
    sync()
end)

mp.register_event('file-loaded', function()
    loaded = true
    applied = false
    sync()
end)

-- lavfi-complex es global: si se queda puesto, el siguiente fichero se abriría
-- con un marco que todavía no tiene cargado y fallaría.
mp.add_hook('on_unload', 50, function()
    loaded = false
    if reselect then
        cancel_reselect()
        mp.set_property('vid', 'auto')
    end
    if applied then
        mp.set_property('lavfi-complex', '')
        mp.set_property_native('glsl-shaders', {})
        applied = false
    end
end)
