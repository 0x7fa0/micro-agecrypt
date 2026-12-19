VERSION = "1.0.0"

local micro = import("micro")
local config = import("micro/config")
local buffer = import("micro/buffer")
local shell = import("micro/shell")
local util = import("micro/util")

local HOME = os.getenv("HOME") or ""
local XDG_CONFIG_HOME = os.getenv("XDG_CONFIG_HOME")
local AGE_CONFIG_DIR = HOME .. "/.config/age"

if XDG_CONFIG_HOME and XDG_CONFIG_HOME ~= "" then
    AGE_CONFIG_DIR = XDG_CONFIG_HOME .. "/age"
end

local IDENTITY_FILE = os.getenv("AGE_CRYPT_IDENTITY") or (AGE_CONFIG_DIR .. "/keys.txt.age")
local PUBLIC_KEY_FILE = os.getenv("AGE_CRYPT_PUBLIC_KEY") or (AGE_CONFIG_DIR .. "/public.txt")
local RECIPIENTS_FILE = os.getenv("AGE_CRYPT_RECIPIENTS") or (AGE_CONFIG_DIR .. "/recipients.txt")
local AGE_ARMOR_BEGIN = "-----BEGIN AGE ENCRYPTED FILE-----"
local AGE_ARMOR_END = "-----END AGE ENCRYPTED FILE-----"

local function extract_age_armor(text)
    text = tostring(text or "")
    local start_pos, start_end = text:find(AGE_ARMOR_BEGIN, 1, true)
    if not start_pos then
        return nil, "age ciphertext start marker not found: " .. AGE_ARMOR_BEGIN
    end
    local _, end_end = text:find(AGE_ARMOR_END, start_end + 1, true)
    if not end_end then
        return nil, "age ciphertext end marker not found: " .. AGE_ARMOR_END
    end
    return text:sub(start_pos, end_end)
end

local function trim(s)
    s = tostring(s or "")
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function shell_quote(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function first_line(text, max_len)
    text = tostring(text or "")
    local line = text:match("[^\r\n]+") or ""
    line = trim(line)
    max_len = max_len or 240
    if #line > max_len then
        line = line:sub(1, max_len) .. "..."
    end
    return line
end

local function failure_message(output, err)
    local msg = first_line(output)
    if msg == "" and err ~= nil then
        msg = first_line(tostring(err))
    end
    if msg == "" then
        msg = "unknown error"
    end
    return msg
end

local function translate_age_error(msg)
    if msg:find("signal: interrupt", 1, true) then
        return "cancelled"
    elseif msg:find("incorrect passphrase", 1, true) then
        return "incorrect passphrase"
    elseif msg:find("can't mix post-quantum and classic recipients", 1, true) then
        return "cannot mix post-quantum and classic age1 recipients in one ciphertext; use the same key type for all recipients"
    elseif msg:find("no identity matched any of the recipients", 1, true) then
        return "the current identity cannot decrypt this ciphertext"
    elseif msg:find("failed to decrypt and authenticate payload chunk", 1, true) then
        return "ciphertext is corrupted or has been tampered with"
    end
    return msg
end

local function show_error(msg)
    micro.InfoBar():Message("agecrypt: " .. first_line(msg, 400))
    return false
end

local function command_available(name)
    local _, err = shell.ExecCommand(
        "sh",
        "-c",
        "command -v " .. shell_quote(name) .. " >/dev/null 2>&1"
    )
    return err == nil
end

local function make_tempdir()
    local out, err = shell.ExecCommand("mktemp", "-d")
    if err ~= nil then
        return nil, failure_message(out, err)
    end

    local dir = trim(out)
    if dir == "" or dir:sub(1, 1) ~= "/" then
        return nil, "mktemp did not return a valid temporary directory"
    end
    return dir
end

local function cleanup_tempdir(dir)
    if dir and dir ~= "" then
        shell.ExecCommand("rm", "-rf", dir)
    end
end

local function read_file(path)
    local file, err = io.open(path, "rb")
    if not file then
        return nil, err
    end
    local data = file:read("*a")
    file:close()
    if data == nil then
        return nil, "failed to read file"
    end
    return data
end

local function write_file(path, data)
    local file, err = io.open(path, "wb")
    if not file then
        return nil, err
    end
    local ok, write_err = file:write(data)
    file:close()
    if not ok then
        return nil, write_err
    end
    return true
end

local function identity_exists()
    local file = io.open(IDENTITY_FILE, "rb")
    if file then
        file:close()
        return true
    end
    return false
end

local function missing_identity_message()
    return "encrypted identity not found: " .. IDENTITY_FILE .. "; generate an age identity and encrypt it with age -p"
end

local function age_command(argv)
    local parts = {"age"}
    for _, arg in ipairs(argv) do
        parts[#parts + 1] = shell_quote(arg)
    end
    return table.concat(parts, " ")
end

local function self_recipients()
    local public_file = io.open(PUBLIC_KEY_FILE, "r")
    if not public_file then
        return nil, "public key file not found: " .. PUBLIC_KEY_FILE .. "; export it from the identity file with age-keygen -y"
    end

    local recipients = {}
    for line in public_file:lines() do
        local trimmed = trim(line)
        if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
            recipients[#recipients + 1] = trimmed
        end
    end
    public_file:close()

    if #recipients == 0 then
        return nil, "public key file is empty: " .. PUBLIC_KEY_FILE
    end
    return recipients
end

local function load_aliases()
    local aliases = {}
    local file = io.open(RECIPIENTS_FILE, "r")
    if not file then
        return aliases
    end

    for line in file:lines() do
        local trimmed = trim(line)
        if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
            local alias, value = trimmed:match("^(%S+)%s+(.+)$")
            if alias and value then
                value = trim(value)
                if value:sub(1, 1) == "=" then
                    value = trim(value:sub(2))
                end
                if value ~= "" then
                    aliases[alias] = value
                    aliases[alias:lower()] = value
                end
            end
        end
    end
    file:close()
    return aliases
end

local function is_direct_recipient(value)
    return value:sub(1, 4) == "age1"
        or value:sub(1, 4) == "ssh-"
        or value:sub(1, 6) == "ecdsa-"
        or value:sub(1, 3) == "sk-"
end

local function resolve_recipients(args)
    args = args or {}
    local recipients = {}
    local seen = {}

    local function add(recipient)
        if recipient ~= "" and not seen[recipient] then
            seen[recipient] = true
            recipients[#recipients + 1] = recipient
        end
    end

    local function add_self()
        local self, err = self_recipients()
        if not self then
            return err
        end
        for _, recipient in ipairs(self) do
            add(recipient)
        end
        return nil
    end

    if #args == 0 then
        local err = add_self()
        if err then
            return nil, err
        end
        return recipients
    end

    local aliases = load_aliases()
    for _, raw in ipairs(args) do
        local arg = trim(raw)
        local lower = arg:lower()
        if arg ~= "" then
            if lower == "me" or lower == "self" then
                local err = add_self()
                if err then
                    return nil, err
                end
            elseif is_direct_recipient(arg) then
                add(arg)
            else
                local recipient = aliases[arg] or aliases[lower]
                if not recipient then
                    return nil, "unknown recipient '" .. arg .. "'; configure an alias in " .. RECIPIENTS_FILE .. " or provide an age1... public key directly"
                end
                add(recipient)
            end
        end
    end

    if #recipients == 0 then
        return nil, "no valid recipients found"
    end
    return recipients
end

local function copy_file_to_clipboard(path)
    local candidates = {}
    local wayland = os.getenv("WAYLAND_DISPLAY")
    local display = os.getenv("DISPLAY")
    local quoted_path = shell_quote(path)
    local wl_flags = "--type 'text/plain;charset=utf-8'"

    local function add_candidate(command, cmdline)
        if command_available(command) then
            candidates[#candidates + 1] = cmdline
        end
    end

    if wayland and wayland ~= "" then
        add_candidate("wl-copy", "wl-copy " .. wl_flags)
    end
    if display and display ~= "" then
        add_candidate("xclip", "xclip -selection clipboard -in -t UTF8_STRING")
        add_candidate("xsel", "xsel --clipboard --input")
    end

    if #candidates == 0 then
        add_candidate("wl-copy", "wl-copy " .. wl_flags)
        add_candidate("xclip", "xclip -selection clipboard -in -t UTF8_STRING")
        add_candidate("xsel", "xsel --clipboard --input")
        add_candidate("pbcopy", "pbcopy")
    end

    if #candidates == 0 then
        return nil, "clipboard tool not found (requires wl-copy, xclip, xsel, or pbcopy)"
    end

    local error_path = path .. ".clipboard-error"
    local last_error = "unknown error"
    for _, cmdline in ipairs(candidates) do
        os.remove(error_path)
        local full_cmd = cmdline
            .. " < " .. quoted_path
            .. " >/dev/null 2>" .. shell_quote(error_path)
        local _, err = shell.ExecCommand("sh", "-c", full_cmd)
        local error_text = read_file(error_path)
        os.remove(error_path)
        if err == nil then
            return true
        end
        last_error = failure_message(error_text, err)
    end
    return nil, "failed to copy to clipboard: " .. last_error
end

local function copy_text_to_clipboard(text)
    local dir, dir_err = make_tempdir()
    if not dir then
        return nil, "failed to create temporary directory: " .. dir_err
    end

    local path = dir .. "/clipboard.txt"
    local ok, write_err = write_file(path, text)
    if not ok then
        cleanup_tempdir(dir)
        return nil, "failed to write temporary file: " .. tostring(write_err)
    end

    local copied, copy_err = copy_file_to_clipboard(path)
    cleanup_tempdir(dir)
    if not copied then
        return nil, copy_err
    end
    return true
end

local function selection_range(bp)
    local cursor = bp.Cursor
    if not cursor or not cursor:HasSelection() then
        return nil, nil, "select some text first"
    end

    local first = cursor.CurSelection[1]
    local second = cursor.CurSelection[2]
    local sx, sy, ex, ey
    if first.Y > second.Y or (first.Y == second.Y and first.X > second.X) then
        sx, sy = second.X, second.Y
        ex, ey = first.X, first.Y
    else
        sx, sy = first.X, first.Y
        ex, ey = second.X, second.Y
    end

    local text = util.String(bp.Buf:Substr(buffer.Loc(sx, sy), buffer.Loc(ex, ey)))
    if not text or text == "" then
        return nil, nil, "the selected text is empty"
    end
    return text, {sx = sx, sy = sy, ex = ex, ey = ey}
end

local function count_chars(s)
    return util.CharacterCountInString(s)
end

local function end_loc_for_text(start_x, start_y, text)
    local newline_count = 0
    local last_newline = 0
    local pos = 1

    while true do
        local found = text:find("\n", pos, true)
        if not found then
            break
        end
        newline_count = newline_count + 1
        last_newline = found
        pos = found + 1
    end

    if newline_count == 0 then
        return start_x + count_chars(text), start_y
    end

    local last_line = text:sub(last_newline + 1):gsub("\r$", "")
    return count_chars(last_line), start_y + newline_count
end

local function replace_selection(bp, info, new_text)
    bp.Buf:Replace(buffer.Loc(info.sx, info.sy), buffer.Loc(info.ex, info.ey), new_text)

    local new_x, new_y = end_loc_for_text(info.sx, info.sy, new_text)
    local cursor = bp.Cursor
    cursor.X = new_x
    cursor.Y = new_y
    cursor:ResetSelection()
    cursor:Relocate()
    cursor:StoreVisualX()
end

local function start_encrypt(plaintext, recipients, dir, pane, info, replace)
    local output_path = dir .. "/ciphertext.age"

    local argv = {"-a"}
    for _, recipient in ipairs(recipients) do
        argv[#argv + 1] = "-r"
        argv[#argv + 1] = recipient
    end
    argv[#argv + 1] = "-o"
    argv[#argv + 1] = output_path

    local finished = false
    local function on_exit(output)
        if finished then
            return
        end
        finished = true

        local ciphertext, read_err = read_file(output_path)
        local armored, armor_err = nil, nil
        if ciphertext and ciphertext ~= "" then
            armored, armor_err = extract_age_armor(ciphertext)
        end
        if not armored then
            cleanup_tempdir(dir)
            local msg = first_line(output)
            if msg == "" and read_err ~= nil then
                msg = first_line(tostring(read_err))
            elseif msg == "" and armor_err ~= nil then
                msg = armor_err
            end
            if msg == "" then
                msg = "age did not produce valid ciphertext"
            end
            show_error("age encryption failed: " .. translate_age_error(msg))
            return
        end

        if replace then
            cleanup_tempdir(dir)
            replace_selection(pane, info, ciphertext)
            micro.InfoBar():Message(string.format("agecrypt: encrypted and replaced selection (recipient count: %d)", #recipients))
            return
        end

        local copied, copy_err = copy_file_to_clipboard(output_path)
        cleanup_tempdir(dir)
        if not copied then
            show_error(copy_err)
            return
        end
        micro.InfoBar():Message(string.format("agecrypt: encrypted and copied ciphertext to clipboard (recipient count: %d)", #recipients))
    end

    local job = shell.JobStart(age_command(argv), nil, nil, on_exit)
    shell.JobSend(job, plaintext)
    local closed, close_err = pcall(function()
        job.Stdin:Close()
    end)
    if not closed then
        finished = true
        pcall(shell.JobStop, job)
        return nil, "failed to close age stdin pipe: " .. tostring(close_err)
    end
    return true
end

local function require_pane(bp)
    bp = bp or micro.CurPane()
    if not bp then
        return nil, "no active editor buffer"
    end
    return bp
end

local function encrypt_impl(bp, args, replace)
    local pane, pane_err = require_pane(bp)
    if not pane then
        return show_error(pane_err)
    end

    local plaintext, info, selection_err = selection_range(pane)
    if not plaintext then
        return show_error(selection_err)
    end

    if not command_available("age") then
        return show_error("age not found; install age first")
    end

    local recipients, recipient_err = resolve_recipients(args)
    if not recipients then
        return show_error(recipient_err)
    end

    local dir, dir_err = make_tempdir()
    if not dir then
        return show_error("failed to create temporary directory: " .. dir_err)
    end

    local started, start_err = start_encrypt(plaintext, recipients, dir, pane, info, replace)
    if not started then
        cleanup_tempdir(dir)
        return show_error(start_err)
    end

    micro.InfoBar():Message("agecrypt: encrypting...")
    return true
end

local function open_plaintext_window(pane, plaintext)
    local ok, buf = pcall(function()
        local new_buf = buffer.NewBuffer(plaintext, "")
        new_buf:SetName("[age plaintext]")
        new_buf:SetOption("readonly", "true")
        return new_buf
    end)
    if not ok then
        return nil, "failed to create read-only plaintext window: " .. tostring(buf)
    end

    local split_ok, split_err = pcall(function()
        pane:HSplitBuf(buf)
    end)
    if not split_ok then
        return nil, "failed to open plaintext split: " .. tostring(split_err)
    end
    return true
end

local function start_decrypt_view(pane, ciphertext)
    if not shell.TermEmuSupported then
        return nil, "micro's built-in terminal emulator is not supported on this platform"
    end

    local armored, armor_err = extract_age_armor(ciphertext)
    if not armored then
        return nil, armor_err
    end

    local dir, dir_err = make_tempdir()
    if not dir then
        return nil, "failed to create temporary directory: " .. dir_err
    end

    local input_path = dir .. "/ciphertext.age"
    local error_log_path = dir .. "/age-error.log"
    local status_path = dir .. "/age-status"

    local ok, write_err = write_file(input_path, armored)
    if not ok then
        cleanup_tempdir(dir)
        return nil, "failed to write temporary file: " .. tostring(write_err)
    end

    local argv = {"--decrypt", "-i", IDENTITY_FILE, input_path}
    local inner = age_command(argv)
        .. " 2>" .. shell_quote(error_log_path)
        .. "; printf \"%s\" \"$?\" > " .. shell_quote(status_path)
    local cmd = "sh -c " .. shell_quote(inner)

    local done = false
    local function on_exit(plaintext)
        if done then
            return
        end
        done = true

        local status_text = trim(read_file(status_path) or "")
        local error_text = read_file(error_log_path)
        cleanup_tempdir(dir)

        if status_text ~= "0" then
            if error_text and trim(error_text) ~= "" then
                local msg = translate_age_error(first_line(error_text))
                show_error("age decryption failed: " .. msg)
            elseif status_text == "130" or status_text == "" then
                show_error("cancelled")
            else
                show_error("age decryption failed (exit status " .. status_text .. ")")
            end
            return
        end

        local opened, open_err = open_plaintext_window(pane, plaintext or "")
        if not opened then
            show_error(open_err)
            return
        end
        micro.InfoBar():Message("agecrypt: plaintext displayed in read-only split (in memory only)")
    end

    local launch_ok, launch_err = pcall(function()
        return shell.RunTermEmulator(pane, cmd, false, true, on_exit, nil)
    end)
    if not launch_ok or launch_err ~= nil then
        done = true
        cleanup_tempdir(dir)
        return nil, "failed to launch decryption terminal: " .. tostring(launch_err)
    end
    return true
end

local function decrypt_view_impl(bp)
    local pane, pane_err = require_pane(bp)
    if not pane then
        return show_error(pane_err)
    end

    local ciphertext, _, selection_err = selection_range(pane)
    if not ciphertext then
        return show_error(selection_err)
    end

    if not identity_exists() then
        return show_error(missing_identity_message())
    end
    if not command_available("age") then
        return show_error("age not found; install age first")
    end

    local started, start_err = start_decrypt_view(pane, ciphertext)
    if not started then
        return show_error(start_err)
    end
    return true
end

function encrypt_clipboard(bp)
    return encrypt_impl(bp, {}, false)
end

function encrypt_replace(bp)
    return encrypt_impl(bp, {}, true)
end

function decrypt_view(bp)
    return decrypt_view_impl(bp)
end

function copy_public_key(bp)
    local recipients, err = self_recipients()
    if not recipients then
        return show_error(err)
    end

    local public_key = table.concat(recipients, "\n") .. "\n"
    local copied, copy_err = copy_text_to_clipboard(public_key)
    if not copied then
        return show_error(copy_err)
    end
    micro.InfoBar():Message("agecrypt: copied local age public key to clipboard")
    return true
end

local function cmd_encrypt(bp, args)
    encrypt_impl(bp, args, false)
end

local function cmd_encrypt_replace(bp, args)
    encrypt_impl(bp, args, true)
end

local function cmd_decrypt_view(bp, args)
    decrypt_view_impl(bp)
end

local function cmd_public_key(bp, args)
    copy_public_key(bp)
end

function init()
    config.MakeCommand("age-encrypt", cmd_encrypt, config.NoComplete)
    config.MakeCommand("age-encrypt-replace", cmd_encrypt_replace, config.NoComplete)
    config.MakeCommand("age-decrypt-view", cmd_decrypt_view, config.NoComplete)
    config.MakeCommand("age-pubkey", cmd_public_key, config.NoComplete)

    config.TryBindKey("Alt-r", "lua:agecrypt.encrypt_clipboard", false)
    config.TryBindKey("Alt-R", "lua:agecrypt.encrypt_replace", false)
    config.TryBindKey("Alt-v", "lua:agecrypt.decrypt_view", false)
    config.TryBindKey("Alt-o", "command-edit:age-encrypt ", false)

    config.AddRuntimeFile("agecrypt", config.RTHelp, "help/agecrypt.md")
end
