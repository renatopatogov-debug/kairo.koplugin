--- Pure LuaJIT STORE-mode ZIP/CBZ builder (no external zip binary required on Kindle).
local bit = require("bit")

local M = {}

local crc_table
local function init_crc_table()
    if crc_table then return end
    crc_table = {}
    for i = 0, 255 do
        local c = i
        for _ = 1, 8 do
            if bit.band(c, 1) ~= 0 then
                c = bit.bxor(bit.rshift(c, 1), 0xEDB88320)
            else
                c = bit.rshift(c, 1)
            end
        end
        crc_table[i] = c
    end
end

local function crc32(data)
    init_crc_table()
    local c = 0xFFFFFFFF
    for i = 1, #data do
        local b = string.byte(data, i)
        c = bit.bxor(bit.rshift(c, 8), crc_table[bit.band(bit.bxor(c, b), 0xFF)])
    end
    return bit.bxor(c, 0xFFFFFFFF) % 0x100000000
end

local function u16(n)
    return string.char(bit.band(n, 0xFF), bit.band(bit.rshift(n, 8), 0xFF))
end

local function u32(n)
    return string.char(
        bit.band(n, 0xFF),
        bit.band(bit.rshift(n, 8), 0xFF),
        bit.band(bit.rshift(n, 16), 0xFF),
        bit.band(bit.rshift(n, 24), 0xFF)
    )
end

--- Pack a list of { name = "001.jpg", path = "/tmp/..." } into a .cbz file.
function M.createFromFiles(entries, output_cbz_path)
    local tmp_cbz = output_cbz_path .. ".part"
    local out, err = io.open(tmp_cbz, "wb")
    if not out then
        return false, "Não foi possível criar CBZ: " .. tostring(err)
    end

    local central_dir = {}
    local offset = 0
    local count = 0

    for _, entry in ipairs(entries) do
        local fh = io.open(entry.path, "rb")
        if fh then
            local data = fh:read("*a")
            fh:close()
            if data and #data > 0 then
                local fname = entry.name
                local size = #data
                local crc = crc32(data)

                -- Local file header (30 bytes + filename)
                local lfh = "PK\3\4"
                    .. u16(20) -- version needed
                    .. u16(0)  -- flags
                    .. u16(0)  -- compression method 0 = STORE
                    .. u16(0)  -- mod time
                    .. u16(0)  -- mod date
                    .. u32(crc)
                    .. u32(size)
                    .. u32(size)
                    .. u16(#fname)
                    .. u16(0)  -- extra len
                    .. fname

                out:write(lfh)
                out:write(data)

                -- Central directory header (46 bytes + filename)
                local cdh = "PK\1\2"
                    .. u16(20) -- version made by
                    .. u16(20) -- version needed
                    .. u16(0)  -- flags
                    .. u16(0)  -- compression method 0 = STORE
                    .. u16(0)  -- mod time
                    .. u16(0)  -- mod date
                    .. u32(crc)
                    .. u32(size)
                    .. u32(size)
                    .. u16(#fname)
                    .. u16(0)  -- extra len
                    .. u16(0)  -- comment len
                    .. u16(0)  -- disk start
                    .. u16(0)  -- internal attrs
                    .. u32(0)  -- external attrs
                    .. u32(offset)
                    .. fname

                central_dir[#central_dir + 1] = cdh
                offset = offset + #lfh + size
                count = count + 1
            end
        end
    end

    if count == 0 then
        out:close()
        os.remove(tmp_cbz)
        return false, "Nenhuma imagem válida para empacotar"
    end

    local cd_blob = table.concat(central_dir)
    out:write(cd_blob)

    -- End of central directory record (22 bytes)
    local eocd = "PK\5\6"
        .. u16(0)
        .. u16(0)
        .. u16(count)
        .. u16(count)
        .. u32(#cd_blob)
        .. u32(offset)
        .. u16(0)

    out:write(eocd)
    out:close()

    os.remove(output_cbz_path)
    local ok_ren, ren_err = os.rename(tmp_cbz, output_cbz_path)
    if not ok_ren then
        os.remove(tmp_cbz)
        return false, tostring(ren_err)
    end
    return true, nil
end

return M
