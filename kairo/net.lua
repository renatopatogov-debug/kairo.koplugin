--- Network helpers modeled after KOReader's tested Kindle Wi-Fi/Trapper pattern.
local http = require("socket.http")
local socket = require("socket")
local socket_url = require("socket.url")
local socketutil = require("socketutil")
local https = require("ssl.https")
local json = require("rapidjson")
local logger = require("logger")
local Trapper = require("ui/trapper")
local ffi = require("ffi")
local bit = require("bit")
local strbuf = require("string.buffer")

local M = {}

local DEFAULT_UA = "Mozilla/5.0 (Linux; Android 11; Kindle) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

--- Run callback once Wi-Fi is connected, waking the Kindle radio if needed.
function M.runWhenOnlineFast(callback)
    local NetworkMgr = require("ui/network/manager")
    if not NetworkMgr:isWifiOn() then
        NetworkMgr:promptWifiOn(callback)
        return
    end
    NetworkMgr:runWhenConnected(callback)
end

function M.urlEncode(str)
    if type(str) ~= "string" then return "" end
    return (str:gsub("\n", "\r\n"):gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

function M.buildQueryString(params)
    if not params or #params == 0 then return "" end
    local parts = {}
    for _, pair in ipairs(params) do
        parts[#parts + 1] = M.urlEncode(tostring(pair[1])) .. "=" .. M.urlEncode(tostring(pair[2]))
    end
    return table.concat(parts, "&")
end

-- Gzip decompression using KOReader's bundled libz via FFI.
-- NOTE: `ffi/loadlib` MUST be required here: it is a KOReader module that
-- *defines* `ffi.loadlib` as a field on the ffi table. It does not exist on
-- the raw LuaJIT ffi table, so without this require the pcall below would
-- always fail and gzip support would be silently disabled.
local libz_ok, libz = pcall(function()
    require("ffi/zlib_h")   -- FFI declarations: uncompress, uLongf, Bytef...
    require("ffi/loadlib")  -- defines ffi.loadlib (monolibtic + libs/ search)
    return ffi.loadlib("z", 1)
end)
local ZLIB_HEADER = "\x78\x9c"
local scratch = strbuf.new()

local function zlib_uncompress_gzip(gzip_data, max_datalen)
    if not libz_ok or not libz then
        return nil, "zlib unavailable"
    end
    local total_len = #gzip_data
    if total_len < 18 then return nil, "Data truncated" end

    local b1, b2, cm, flg = string.byte(gzip_data, 1, 4)
    if b1 ~= 0x1F or b2 ~= 0x8B or cm ~= 8 then
        return nil, "Invalid gzip header"
    end

    local pos = 11
    if bit.band(flg, 0x04) ~= 0 then -- FEXTRA
        if pos + 1 > total_len - 8 then return nil, "Data truncated" end
        local lo, hi = string.byte(gzip_data, pos, pos + 1)
        pos = pos + 2 + lo + hi * 256
    end
    if bit.band(flg, 0x08) ~= 0 then -- FNAME
        local z = gzip_data:find("\0", pos, true)
        if not z then return nil, "Data truncated" end
        pos = z + 1
    end
    if bit.band(flg, 0x10) ~= 0 then -- FCOMMENT
        local z = gzip_data:find("\0", pos, true)
        if not z then return nil, "Data truncated" end
        pos = z + 1
    end
    if bit.band(flg, 0x02) ~= 0 then -- FHCRC
        pos = pos + 2
    end

    local deflate_len = (total_len - 8) - (pos - 1)
    if deflate_len <= 0 then return nil, "Data truncated" end

    local i1, i2, i3, i4 = string.byte(gzip_data, total_len - 3, total_len)
    local isize = i1 + i2 * 256 + i3 * 65536 + i4 * 16777216
    local init_len = math.min(math.max(isize + 64, total_len * 4, 65536), max_datalen)

    local src_ptr = ffi.cast("const uint8_t*", gzip_data)
    scratch:reset()
    scratch:put(ZLIB_HEADER)
    scratch:putcdata(src_ptr + (pos - 1), deflate_len)
    local payload_ptr, payload_len = scratch:ref()

    local function try_uncompress(buf_size)
        local buf = ffi.new("uint8_t[?]", buf_size)
        local buflen = ffi.new("unsigned long[1]", buf_size)
        local res = libz.uncompress(buf, buflen, ffi.cast("const unsigned char*", payload_ptr), payload_len)
        return res, buf, buflen[0]
    end

    local res, buf, actual_len = try_uncompress(init_len)
    if res == -5 and init_len < max_datalen then -- Z_BUF_ERROR
        res, buf, actual_len = try_uncompress(max_datalen)
    end
    local out_len = tonumber(actual_len) or 0
    -- libz.uncompress expects a 4-byte Adler-32 trailer, whereas gzip ends with
    -- CRC32+ISIZE, so a complete gzip stream returns Z_DATA_ERROR (-3) at the
    -- trailer boundary. Confirming out_len == isize rules out truncated bodies.
    if res == 0 or (res == -3 and out_len > 0 and (isize == 0 or out_len == isize)) then
        return ffi.string(buf, out_len)
    end
    return nil, "Zlib uncompress error: " .. tostring(res)
end

function M.getHeader(headers, header_name)
    if type(headers) ~= "table" or type(header_name) ~= "string" then return nil end
    local lower_name = header_name:lower()
    for k, v in pairs(headers) do
        if type(k) == "string" and k:lower() == lower_name then
            return v
        end
    end
    return nil
end

local function is_gzip(headers)
    local enc = M.getHeader(headers, "content-encoding")
    return enc and enc:lower():find("gzip", 1, true) ~= nil
end

local function copyHeaders(extra, allow_gzip)
    local h = {
        ["User-Agent"] = DEFAULT_UA,
    }
    if allow_gzip and libz_ok then
        h["Accept-Encoding"] = "gzip"
    end
    if type(extra) == "table" then
        for k, v in pairs(extra) do
            h[k] = v
        end
    end
    return h
end

--- Perform an HTTP/HTTPS GET request with redirect support.
function M.httpGet(url, headers, timeout, maxtime, _redirects)
    _redirects = _redirects or 0
    local parsed = socket_url.parse(url)
    if not parsed or (parsed.scheme ~= "http" and parsed.scheme ~= "https") then
        return false, "INVALID_URL", "URL inválida: " .. tostring(url)
    end
    if parsed.scheme == "https" then
        https.cert_verify = false
    end

    timeout = timeout or 10
    maxtime = maxtime or 30
    socketutil:set_timeout(timeout, maxtime)

    local req_headers = copyHeaders(headers, true)
    local sink = {}
    local request = {
        url = url,
        method = "GET",
        headers = req_headers,
        sink = socketutil.table_sink(sink),
        redirect = false,
    }

    local code, resp_headers, status = socket.skip(1, http.request(request))
    local content = table.concat(sink)
    socketutil:reset_timeout()

    if code == socketutil.TIMEOUT_CODE or
       code == socketutil.SSL_HANDSHAKE_CODE or
       code == socketutil.SINK_TIMEOUT_CODE
    then
        return false, "TIMEOUT", "Tempo limite esgotado"
    end

    if resp_headers == nil then
        logger.warn("KairoNet error:", status or code)
        return false, "NETWORK_ERROR", tostring(status or code or "Erro de rede")
    end

    local num_code = tonumber(code)
    if (num_code == 301 or num_code == 302 or num_code == 303 or num_code == 307 or num_code == 308) and _redirects < 5 then
        local loc = M.getHeader(resp_headers, "location")
        if loc and loc ~= "" then
            local next_url = socket_url.absolute(url, loc)
            return M.httpGet(next_url, headers, timeout, maxtime, _redirects + 1)
        end
    end

    if is_gzip(resp_headers) and #content > 0 then
        local decompressed, err = zlib_uncompress_gzip(content, 16 * 1024 * 1024)
        if not decompressed then
            return false, "DECOMPRESS_ERROR", tostring(err)
        end
        content = decompressed
    end

    return true, num_code or code, content, resp_headers
end

--- Stream a binary file (e.g. manga page image) directly to disk.
function M.downloadFile(url, dest_path, headers, timeout, maxtime, _redirects)
    _redirects = _redirects or 0
    local parsed = socket_url.parse(url)
    if not parsed or (parsed.scheme ~= "http" and parsed.scheme ~= "https") then
        return false, "URL inválida"
    end
    if parsed.scheme == "https" then
        https.cert_verify = false
    end

    local tmp_path = dest_path .. ".part"
    local fh, open_err = io.open(tmp_path, "wb")
    if not fh then
        return false, "Erro ao criar arquivo: " .. tostring(open_err)
    end

    local req_headers = copyHeaders(headers, false)

    socketutil:set_timeout(timeout or 15, maxtime or 45)
    local request = {
        url = url,
        method = "GET",
        headers = req_headers,
        sink = socketutil.file_sink(fh),
        redirect = false,
    }

    local code, resp_headers, status = socket.skip(1, http.request(request))
    socketutil:reset_timeout()
    if io.type(fh) == "file" then
        pcall(fh.close, fh)
    end

    if code == socketutil.TIMEOUT_CODE or
       code == socketutil.SSL_HANDSHAKE_CODE or
       code == socketutil.SINK_TIMEOUT_CODE
    then
        os.remove(tmp_path)
        return false, "Tempo limite esgotado"
    end

    if resp_headers == nil then
        os.remove(tmp_path)
        return false, tostring(status or code or "Erro de rede")
    end

    local num_code = tonumber(code)
    if (num_code == 301 or num_code == 302 or num_code == 303 or num_code == 307 or num_code == 308) and _redirects < 5 then
        os.remove(tmp_path)
        local loc = M.getHeader(resp_headers, "location")
        if loc and loc ~= "" then
            local next_url = socket_url.absolute(url, loc)
            return M.downloadFile(next_url, dest_path, headers, timeout, maxtime, _redirects + 1)
        end
    end

    if num_code ~= 200 then
        os.remove(tmp_path)
        return false, "HTTP " .. tostring(code)
    end

    os.remove(dest_path)
    local ok_ren, ren_err = os.rename(tmp_path, dest_path)
    if not ok_ren then
        os.remove(tmp_path)
        return false, tostring(ren_err)
    end

    return true, nil
end

--- Fetch raw text inside a cancellable Trapper subprocess.
--- Caller owns closing msg_or_widget so multi-request flows stay visible.
function M.fetchText(url, headers, msg_or_widget, timeout, maxtime)
    local completed, ok, code, body = Trapper:dismissableRunInSubprocess(function()
        return M.httpGet(url, headers, timeout, maxtime)
    end, msg_or_widget)

    if not completed then
        return nil, "CANCELLED"
    end
    if not ok then
        return nil, tostring(body or code)
    end
    if code ~= 200 then
        return nil, "HTTP " .. tostring(code)
    end
    return body, nil
end

--- Fetch and decode JSON inside a cancellable Trapper subprocess.
function M.fetchJSON(url, headers, msg_or_widget, timeout, maxtime)
    local h = copyHeaders(headers, true)
    h["Accept"] = h["Accept"] or "application/json"
    local body, err = M.fetchText(url, h, msg_or_widget, timeout, maxtime)
    if not body then
        return nil, err
    end
    local ok, parsed = pcall(json.decode, body)
    if not ok or type(parsed) ~= "table" then
        return nil, "Falha ao interpretar JSON"
    end
    return parsed, nil
end

return M
