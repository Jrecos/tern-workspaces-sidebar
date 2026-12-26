local function uuid(value)
    if type(value) ~= 'string' then return nil end
    local a, b, c, d, e = value:match('^([0-9a-f]+)%-([0-9a-f]+)%-([0-9a-f]+)%-([0-9a-f]+)%-([0-9a-f]+)$')
    if a and #a == 8 and #b == 4 and #c == 4 and #d == 4 and #e == 12 then return value end
    return nil
end

return function(agents)
    local sessions, panes = {}, {}
    for pane, agent in pairs(agents) do
        local file = agent.omp_session_file
        local session = type(file) == 'string' and uuid(file:match('_([^_/]+)%.jsonl$')) or nil
        if session then
            sessions[pane] = session
            if panes[session] == nil then panes[session] = pane else panes[session] = false end
        end
    end

    local parents = {}
    for pane, agent in pairs(agents) do
        local command = agent.command
        if type(command) == 'string' and agent.state ~= 'exited' then
            local parent, executable, child = command:match('^env %-u OMPCODE TERN_LEAD_SESSION=(%S+) (.-) %-%-session%-id=(%S+)')
            if parent and (executable:match('^%S*/omp$') or executable:match("^'[^']*/omp'$")) then
                local lead = panes[parent]
                if lead and lead ~= pane and agents[lead].state ~= 'exited' and sessions[pane] == child and panes[child] == pane then
                    parents[pane] = lead
                end
            end
        end
    end

    local seen, cyclic = {}, {}
    for pane in pairs(parents) do
        local cursor = pane
        while cursor and parents[cursor] and not seen[cursor] do
            seen[cursor] = pane
            cursor = parents[cursor]
        end
        if cursor and parents[cursor] and seen[cursor] == pane then
            local first = cursor
            repeat
                cyclic[cursor] = true
                cursor = parents[cursor]
            until cursor == first
        end
    end
    for pane in pairs(cyclic) do parents[pane] = nil end
    return parents
end
