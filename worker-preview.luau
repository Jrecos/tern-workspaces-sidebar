local tray = require('./tray')
local preview = {}
local selected, sequence = nil, 0

local function ownsPane(cx, target)
    for _, agent in cx.agents:list() do
        if agent.pane == target.pane then return agent.omp_session_file == target.file end
    end
    return false
end

local function close()
    selected = nil
    tern.ui.unmount('worker')
end

local function clicked(ev, cx)
    local target = selected
    if not target or ev.value ~= target.token then return end
    if ev.key == 'close' then
        close()
    elseif ev.key == 'retry' then
        if ownsPane(cx, target) and tray.retry(cx, target.pane, target.ref) then
            close()
        else
            cx:toast('info', 'This task is no longer available to retry')
        end
    end
end

local function load(cx, target, model)
    if selected ~= target then return end
    local request = {op = 'worker', file = target.file, ref = target.ref}
    cx.hosts:send(target.host, request, {timeout_ms = 5000}):next(function(answer, err, window)
        if selected ~= target or not window then return end
        model.rows = answer and answer.rows or {}
        model.error = err or (answer and answer.error)
        local outdated = model.error == 'Unknown operation'
        if outdated then
            model.error = 'Update Workspaces Sidebar on the worker host to read its transcript.'
        end
        tern.ui.update('worker', model)
        if err or outdated then return end
        if model.status ~= 'running' and model.status ~= 'queued' then return end
        tern.timer(2000, function(nextCx)
            if selected ~= target then return end
            model.status = 'finished'
            if ownsPane(nextCx, target) then
                for _, card in tray.read(nextCx, target.pane) or {} do
                    if card.ref == target.ref then model.status = card.status; break end
                end
            end
            model.retry = model.status == 'failed'
            load(nextCx, target, model)
        end)
    end)
end

function preview.show(cx, target)
    if selected then close() end
    sequence += 1
    target = table.clone(target)
    target.token = tostring(sequence)
    selected = target
    local model = {token = target.token, ref = target.ref, status = target.status, rows = {}, retry = target.status == 'failed'}
    tern.ui.mount('worker', {
        ui = 'preview', slot = 'statusbar.popover', model = model, event = clicked,
        closed = function(reason, message, window)
            if selected ~= target then return end
            selected = nil
            if reason == 'failed' then window:toast('error', 'Could not show worker', message) end
        end,
    })
    load(cx, target, model)
end

return preview
