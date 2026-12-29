local artifact = require("artifact")

function PLUGIN:PreInstall(ctx)
    if ctx.version ~= "1.0.0" then
        error("unknown version: " .. ctx.version, 0)
    end
    local target = artifact.current()
    return { version = ctx.version, url = target.url, sha256 = target.sha256 }
end
