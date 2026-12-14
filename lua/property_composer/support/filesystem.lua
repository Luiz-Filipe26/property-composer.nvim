local IS_WINDOWS = vim.fn.has("win32") == 1
local PATH_SEPARATOR = IS_WINDOWS and "\\" or "/"
local PATH_SEPARATOR_PATTERN = IS_WINDOWS and "[/\\]" or "/"
local PATH_PREFIX_PATTERN = IS_WINDOWS and "^(.-)([^/\\]*)$" or "^(.-)([^/]*)$"

---@alias FilesystemPathKind "file"|"directory"

---@class FilesystemPathCandidate
---@field suffix string Entry name, followed by a separator for directories.
---@field path string Completed path in the caller's notation.

local M, P

---@class PropertyComposerFilesystem
M = {
    ---Report whether the prefix contains a directory separator for this platform.
    ---@param prefix string
    ---@return boolean
    has_path_separator = function(prefix)
        return prefix:find(PATH_SEPARATOR_PATTERN) ~= nil
    end,

    ---Find paths matching the portion of the last segment already typed.
    ---Directories are also offered for file targets so the user can descend.
    ---@param prefix string
    ---@param cwd string
    ---@param kind FilesystemPathKind
    ---@return FilesystemPathCandidate[]
    find_path_candidates = function(prefix, cwd, kind)
        local directory, partial = P.split_path_prefix(prefix)
        local separator = directory:match(PATH_SEPARATOR_PATTERN .. "$") or PATH_SEPARATOR
        local match_prefix = IS_WINDOWS and vim.fn.tolower(partial) or partial
        local absolute = P.resolve_path(directory, cwd)
        local scan = vim.uv.fs_scandir(absolute)
        local candidates = {}
        if not scan then
            return candidates
        end
        while true do
            local name, file_type = vim.uv.fs_scandir_next(scan)
            if not name then break end
            local match_name = IS_WINDOWS and vim.fn.tolower(name) or name
            if vim.startswith(match_name, match_prefix) and (name:sub(1, 1) ~= "." or partial:sub(1, 1) == ".") then
                local is_directory = file_type == "directory"
                if file_type == "link" or not file_type then
                    local stat = vim.uv.fs_stat(P.join_relative_path(absolute, name))
                    is_directory = stat ~= nil and stat.type == "directory"
                end
                if is_directory or kind == "file" then
                    local suffix = name .. (is_directory and separator or "")
                    candidates[#candidates + 1] = { suffix = suffix, path = directory .. suffix }
                end
            end
        end
        table.sort(candidates, function(a, b) return a.path < b.path end)
        return candidates
    end,

    ---Accept a path of the requested kind, or an unused path when creation is allowed.
    ---@param path string
    ---@param cwd string
    ---@param kind FilesystemPathKind
    ---@param allow_new? boolean Defaults to true.
    ---@return boolean
    accepts_path = function(path, cwd, kind, allow_new)
        if path == "" then return allow_new ~= false end
        local absolute_path = P.resolve_path(path, cwd)
        local stat, _, stat_error = vim.uv.fs_stat(absolute_path)
        if stat then
            return stat.type == kind
        end
        if allow_new == false or stat_error ~= "ENOENT" then
            return false
        end
        -- A dangling symlink still occupies the path.
        local _, _, link_error = vim.uv.fs_lstat(absolute_path)
        return link_error == "ENOENT"
    end,
}

---@class PropertyComposerFilesystemPrivate
P = {
    ---@param prefix string
    ---@return string directory
    ---@return string partial
    split_path_prefix = function(prefix)
        local directory, partial = prefix:match(PATH_PREFIX_PATTERN)
        if IS_WINDOWS and directory == "" then
            local drive, rest = prefix:match("^(%a:)(.*)$")
            if drive then return drive, rest end
        end
        return directory, partial
    end,

    ---@param path string
    ---@param cwd string
    ---@return string
    resolve_path = function(path, cwd)
        if path:match("^~" .. PATH_SEPARATOR_PATTERN) then
            path = P.join_relative_path(vim.fn.expand("~"), path:sub(3))
        end
        if IS_WINDOWS then
            return P.resolve_windows_path(path:gsub("/", "\\"), cwd:gsub("/", "\\"))
        end
        if vim.fn.isabsolutepath(path) == 1 then
            return path
        end
        return P.join_relative_path(cwd, path)
    end,

    ---@param path string Path with Windows separators.
    ---@param cwd string Composition directory with Windows separators.
    ---@return string
    resolve_windows_path = function(path, cwd)
        local drive = cwd:match("^%a:")
        if path:sub(1, 1) == "\\" and path:sub(2, 2) ~= "\\" then
            -- A single leading separator is relative to the composition's volume.
            local volume = drive or cwd:match("^\\\\[^\\]+\\[^\\]+")
            return (volume or "") .. path
        end
        if vim.fn.isabsolutepath(path) == 1 then
            return path
        end
        local specified_drive, relative = path:match("^(%a:)(.*)$")
        if specified_drive then
            if drive and specified_drive:lower() == drive:lower() then
                return P.join_relative_path(cwd, relative)
            end
            -- Windows resolves a drive-relative path on another drive using that drive's cwd.
            return path
        end
        return P.join_relative_path(cwd, path)
    end,

    ---@param cwd string
    ---@param path string Relative path.
    ---@return string
    join_relative_path = function(cwd, path)
        if IS_WINDOWS then
            -- Keep UNC prefixes intact and leave "." and ".." to the filesystem.
            if path == "" then return cwd end
            local separator = cwd:match(PATH_SEPARATOR_PATTERN .. "$") and "" or PATH_SEPARATOR
            return cwd .. separator .. path
        end
        return vim.fs.joinpath(cwd, path)
    end,
}

return M
