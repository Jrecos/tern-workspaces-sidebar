type Model = {
    ref: string,
    status: string,
    rows: {{label: string, text: string}},
    error: string?,
    retry: boolean,
    token: string,
}

local kit = tern.kit
local view = kit.view()
local previousRef
local model: Model

local function render(ui, fresh: Model)
    model = fresh
    view.render(ui, '', nil, function(root)
        local panel = kit.el(root, 'preview', 'section', {
            class = 'wp-preview', role = 'region', tabindex = '0',
            ['aria-label'] = 'Worker transcript '..model.ref,
        })
        local header = kit.el(panel, 'header', 'header', {class = 'wp-preview-header'})
        kit.el(header, 'icon', 'span', {
            class = 'wp-preview-icon', icon = 'app-omp', ['aria-hidden'] = 'true',
        })
        local heading = kit.el(header, 'heading', 'div', {class = 'wp-preview-heading'})
        kit.el(heading, 'title', 'h2', {class = 'wp-preview-title', text = 'Worker transcript'})
        kit.el(heading, 'ref', 'div', {class = 'wp-preview-ref', text = model.ref, title = model.ref})
        kit.el(header, 'status', 'span', {
            class = 'wp-preview-status', text = model.status, role = 'status',
            ['data-status'] = string.lower(model.status),
        })
        local close = kit.el(header, 'close', 'button', {
            class = 'wp-preview-close', type = 'button', title = 'Close transcript · Escape',
            ['aria-label'] = 'Close worker transcript',
            on = {click = function() ui.send('close', 'click', model.token) end},
        })
        kit.el(close, 'icon', 'span', {icon = 'x', ['aria-hidden'] = 'true'})

        local transcript = kit.el(panel, 'transcript', 'div', {
            class = 'wp-preview-transcript', tabindex = '0',
            ['aria-label'] = 'Transcript messages',
        })
        if previousRef ~= model.ref then
            ui.follow(transcript.key)
            previousRef = model.ref
        end
        for index, row in model.rows do
            local message = kit.el(transcript, index, 'article', {class = 'wp-preview-row'})
            kit.el(message, 'label', 'h3', {class = 'wp-preview-label', text = row.label})
            kit.el(message, 'text', 'div', {class = 'wp-preview-text', text = row.text})
        end
        if model.error and model.error ~= '' then
            local failure = kit.el(transcript, 'error', 'section', {
                class = 'wp-preview-error', role = 'alert',
            })
            kit.el(failure, 'heading', 'h3', {class = 'wp-preview-label', text = 'Transcript unavailable'})
            kit.el(failure, 'text', 'div', {class = 'wp-preview-text', text = model.error})
        elseif #model.rows == 0 then
            kit.el(transcript, 'empty', 'div', {
                class = 'wp-preview-empty', text = 'No transcript messages yet.',
            })
        end
        local footer = kit.el(panel, 'footer', 'footer', {class = 'wp-preview-footer'})
        kit.el(footer, 'hint', 'span', {
            class = 'wp-preview-hint', text = 'Scroll up to read earlier messages',
        })
        if model.retry then
            kit.el(footer, 'retry', 'button', {
                class = 'wp-preview-retry', type = 'button', text = 'Retry',
                on = {click = function() ui.send('retry', 'click', model.token) end},
            })
        end
        kit.el(footer, 'escape', 'kbd', {class = 'wp-preview-key', text = 'Esc'})
    end)
end

return {
    mount = render,
    update = render,
    event = view.event,
}
