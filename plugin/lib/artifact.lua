local M = {}

-- Version 1.0.0 has one recorded checksum, asset 1's. The artifact served
-- for that version can change: plugin/artifact.txt selects asset 1 or
-- asset 2, so repro.sh can simulate the publisher replacing the artifact
-- under the same version while the recorded checksum stays asset 1's.
-- repro.sh passes the artifact file path and the asset server base URL
-- through the environment, because the port is chosen at runtime and
-- hooks cannot locate the copied plugin directory.
local files = {
    ["1"] = "repro-tool-1.tar.gz",
    ["2"] = "repro-tool-2.tar.gz",
}
local recorded_sha256 = "d5bb0d01d6a13337c38fe83cee55797c5a95d38ea29fbde87a8dfa55fe159bae"

function M.current()
    local artifact_file = os.getenv("REPRO_ARTIFACT_FILE")
        or error("REPRO_ARTIFACT_FILE is not set; run ./repro.sh", 0)
    local base_url = os.getenv("REPRO_ASSET_BASE_URL")
        or error("REPRO_ASSET_BASE_URL is not set; run ./repro.sh", 0)
    local handle = io.open(artifact_file, "r")
        or error("cannot read " .. artifact_file, 0)
    local value = handle:read("*l")
    handle:close()
    local file = files[value]
        or error("artifact.txt must contain 1 or 2, got: " .. tostring(value), 0)
    return { url = base_url .. "/" .. file, sha256 = recorded_sha256 }
end

return M
