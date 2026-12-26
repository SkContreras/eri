-- Benchmark only. Never loaded by the episode player.

local utils = require 'mp.utils'
local warmup, duration = 0.75, tonumber(os.getenv("ERI_BENCH_SECONDS"))
local started, first, last, samples, worst = nil, nil, nil, {}, nil

mp.register_event("playback-restart", function()
    if not started then started = mp.get_time() end
end)

mp.add_periodic_timer(0.1, function()
    if not started then return end
    local elapsed = mp.get_time() - started - warmup
    if elapsed < 0 then return end
    local drops = mp.get_property_number('frame-drop-count')
    first = first or drops
    local av = mp.get_property_number("avsync")
    if av then worst = math.max(worst or 0, math.abs(av)) end
    local report = mp.get_property_native("vo-passes")
    local total, names = 0, {}
    for _, pass in ipairs(report and report.fresh or {}) do
        total = total + (pass.avg or 0)
        table.insert(names, pass.desc or '')
    end
    if total > 0 then table.insert(samples, total / 1e6) end
    if #names > 0 then last = names end
    if elapsed < duration then return end
    local out = assert(io.open("passes.json", "w"))
    local payload = utils.format_json({
        passes = last, render_ms = samples, avsync_max_s = worst,
        drops = drops and first and (drops - first), elapsed_s = elapsed,
        width = mp.get_property_number('osd-width'),
        height = mp.get_property_number('osd-height'),
        decoder = mp.get_property("hwdec-current"),
    })
    out:write(assert(payload))
    out:close()
    mp.commandv("screenshot-to-file", "result.png", "window")
    mp.commandv("quit")
end)
