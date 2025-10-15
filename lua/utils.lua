-- utils.lua
-- 工具函数模块

local _M = {}

-- 字符串分割函数
-- @param str: 待分割的字符串
-- @param delimiter: 分隔符
-- @return: 分割后的数组
function _M.split(str, delimiter)
    local result = {}
    local pattern = string.format("([^%s]+)", delimiter)
    for match in string.gmatch(str, pattern) do
        table.insert(result, match)
    end
    return result
end

-- 路径模式匹配函数
-- @param pattern: 路径模式,支持 * 和 **
-- @param path: 实际请求路径
-- @return: 是否匹配 (true/false)
function _M.path_match(pattern, path)
    -- 移除首尾斜杠
    pattern = pattern:gsub("^/+", ""):gsub("/+$", "")
    path = path:gsub("^/+", ""):gsub("/+$", "")
    
    -- 分割路径段
    local pattern_parts = _M.split(pattern, "/")
    local path_parts = _M.split(path, "/")
    
    local pi = 1  -- pattern index
    local ppi = 1 -- path index
    
    while pi <= #pattern_parts and ppi <= #path_parts do
        local p_seg = pattern_parts[pi]
        
        if p_seg == "**" then
            -- ** 匹配任意层级
            -- 如果 ** 是最后一段,直接匹配成功
            if pi == #pattern_parts then
                return true
            end
            
            -- 尝试匹配后续段
            for j = ppi, #path_parts do
                local sub_pattern = {}
                for k = pi + 1, #pattern_parts do
                    table.insert(sub_pattern, pattern_parts[k])
                end
                local sub_path = {}
                for k = j, #path_parts do
                    table.insert(sub_path, path_parts[k])
                end
                
                if _M.path_match(table.concat(sub_pattern, "/"), table.concat(sub_path, "/")) then
                    return true
                end
            end
            return false
            
        elseif p_seg == "*" then
            -- * 匹配单个段
            pi = pi + 1
            ppi = ppi + 1
            
        elseif p_seg == path_parts[ppi] then
            -- 精确匹配
            pi = pi + 1
            ppi = ppi + 1
            
        else
            -- 不匹配
            return false
        end
    end
    
    -- 检查是否都遍历完成
    return pi > #pattern_parts and ppi > #path_parts
end

-- HTTP 方法匹配
-- @param allowed_methods: 允许的方法数组,支持 "*"
-- @param request_method: 请求方法
-- @return: 是否匹配
function _M.method_match(allowed_methods, request_method)
    if not allowed_methods or #allowed_methods == 0 then
        return true
    end
    
    for _, method in ipairs(allowed_methods) do
        if method == "*" or method == request_method then
            return true
        end
    end
    
    return false
end

-- 集合交集判断
-- @param set1: 集合1 (数组)
-- @param set2: 集合2 (数组)
-- @return: 是否有交集
function _M.has_intersection(set1, set2)
    if not set1 or not set2 then
        return false
    end
    
    -- 创建哈希表提高查找效率
    local hash = {}
    for _, v in ipairs(set1) do
        hash[v] = true
    end
    
    for _, v in ipairs(set2) do
        if hash[v] then
            return true
        end
    end
    
    return false
end

-- 计算路径优先级分数
-- @param path: 路径模式
-- @return: 优先级分数 (越大越优先)
function _M.calculate_specificity(path)
    local score = 0
    local parts = _M.split(path:gsub("^/+", ""):gsub("/+$", ""), "/")
    
    for _, part in ipairs(parts) do
        if part == "**" then
            score = score + 1  -- 最低优先级
        elseif part == "*" then
            score = score + 10  -- 中等优先级
        else
            score = score + 100  -- 精确段最高优先级
        end
    end
    
    -- 路径段数量也影响优先级
    score = score + (#parts * 1000)
    
    return score
end

-- 提取 JWT Token
-- @param authorization_header: Authorization 请求头
-- @return: token 字符串或 nil
function _M.extract_jwt(authorization_header)
    if not authorization_header then
        return nil
    end
    
    -- 检查 "Bearer " 前缀
    local prefix = "Bearer "
    if authorization_header:sub(1, #prefix) == prefix then
        return authorization_header:sub(#prefix + 1)
    end
    
    return nil
end

-- 表深拷贝
-- @param orig: 原始表
-- @return: 拷贝后的表
function _M.deep_copy(orig)
    local orig_type = type(orig)
    local copy
    if orig_type == 'table' then
        copy = {}
        for orig_key, orig_value in next, orig, nil do
            copy[_M.deep_copy(orig_key)] = _M.deep_copy(orig_value)
        end
        setmetatable(copy, _M.deep_copy(getmetatable(orig)))
    else
        copy = orig
    end
    return copy
end

-- JSON 编码 (简单实现)
-- @param obj: Lua 对象
-- @return: JSON 字符串
function _M.json_encode(obj)
    local cjson = require("cjson.safe")
    return cjson.encode(obj)
end

-- JSON 解码
-- @param json_str: JSON 字符串
-- @return: Lua 对象
function _M.json_decode(json_str)
    local cjson = require("cjson.safe")
    return cjson.decode(json_str)
end

-- 日志记录辅助函数
-- @param level: 日志级别
-- @param message: 日志消息
-- @param context: 上下文信息 (可选)
function _M.log(level, message, context)
    local log_func = ngx.log
    local log_level = ngx[level:upper()] or ngx.INFO
    
    if context then
        local ctx_str = _M.json_encode(context)
        log_func(log_level, message, " | Context: ", ctx_str)
    else
        log_func(log_level, message)
    end
end

return _M
