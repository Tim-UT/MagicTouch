-- Hammerspoon 1.x diagnostic configuration. Logs only pressure transitions and click counts.
local outputPath = hs.configdir .. "/hammerspoon-stage.log"
local types = hs.eventtap.event.types
local function log(message)
    local stream = assert(io.open(outputPath, "a"))
    stream:write(string.format("%.6f %s\n", hs.timer.absoluteTime() / 1e9, message))
    stream:close()
end

local lastStage, lastApp
local function callback(event)
    local app = hs.application.frontmostApplication()
    local bundle = app and app:bundleID() or "(unknown)"
    local kind = event:getType()
    if kind == types.leftMouseDown or kind == types.leftMouseUp then
        log(string.format("app=%s mouse=%s", bundle, kind == types.leftMouseDown and "down" or "up"))
        if kind == types.leftMouseUp then lastStage = nil end
        return false
    end

    local detail = event:getTouchDetails()
    if detail and detail.stage ~= nil and (detail.stage ~= lastStage or bundle ~= lastApp) then
        log(string.format("app=%s stage=%d pressure=%.4f transition=%+.4f behavior=%s",
            bundle, detail.stage, detail.pressure, detail.stageTransition, detail.pressureBehavior))
        lastStage, lastApp = detail.stage, bundle
    end
    return false
end

forceShortcutStageProbe = hs.eventtap.new({types.gesture, types.leftMouseDown, types.leftMouseUp}, callback):start()
log(string.format("ready=%s trusted=%s", tostring(forceShortcutStageProbe:isEnabled()),
    tostring(hs.accessibilityState(false))))
