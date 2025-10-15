-- init.lua
-- 规则初始化模块 - 在 Nginx 启动时加载和处理规则配置

local _M = {}
local utils = require("utils")

-- 读取 YAML 文件
-- @param file_path: 文件路径
-- @return: 文件内容字符串
local function read_file(file_path)
    local file, err = io.open(file_path, "r")
    if not file then
        return nil, "Cannot open file: " .. tostring(err)
    end
    
    local content = file:read("*all")
    file:close()
    
    return content
end

-- 解析 YAML 配置
-- @param yaml_content: YAML 内容字符串
-- @return: 解析后的 Lua 表
local function parse_yaml(yaml_content)
    local lyaml = require("lyaml")
    local ok, result = pcall(lyaml.load, yaml_content)
    
    if not ok then
        return nil, "YAML parsing error: " .. tostring(result)
    end
    
    return result
end

-- 递归展开规则 - 将嵌套的 sub 规则转换为绝对路径
-- @param rule: 规则对象
-- @param parent_path: 父路径 (默认为 "")
-- @param flattened: 展开后的规则数组
local function flatten_rules(rule, parent_path, flattened)
    parent_path = parent_path or ""
    flattened = flattened or {}
    
    -- 构建当前规则的完整路径
    local full_path = rule.path
    
    -- 创建当前规则的副本 (不包含 sub)
    local flat_rule = {
        path = full_path,
        methods = rule.methods or {"*"},
        policy = rule.policy,
        org = rule.org or "public",
        required_roles = rule.required_roles or {}
    }
    
    -- 计算优先级分数
    flat_rule.specificity = utils.calculate_specificity(full_path)
    
    -- 添加到扁平化列表
    table.insert(flattened, flat_rule)
    
    -- 递归处理子规则
    if rule.sub then
        for _, sub_rule in ipairs(rule.sub) do
            flatten_rules(sub_rule, "", flattened)
        end
    end
    
    return flattened
end

-- 规则排序 - 按优先级降序排序
-- @param rules: 规则数组
-- @return: 排序后的规则数组
local function sort_rules(rules)
    table.sort(rules, function(a, b)
        -- 优先级分数越高,越优先
        if a.specificity ~= b.specificity then
            return a.specificity > b.specificity
        end
        
        -- 优先级相同时,比较路径长度
        return #a.path > #b.path
    end)
    
    return rules
end

-- 加载规则配置
-- @param config_path: 配置文件路径
-- @return: 成功返回 true,失败返回 nil 和错误信息
function _M.load_rules(config_path)
    ngx.log(ngx.NOTICE, "Loading rules from: ", config_path)
    
    -- 读取文件
    local yaml_content, err = read_file(config_path)
    if not yaml_content then
        return nil, err
    end
    
    -- 解析 YAML
    local config, err = parse_yaml(yaml_content)
    if not config then
        return nil, err
    end
    
    -- 检查配置结构
    if not config.rules or type(config.rules) ~= "table" then
        return nil, "Invalid config: 'rules' field not found or not a table"
    end
    
    -- 展开规则
    local flattened_rules = {}
    for _, rule in ipairs(config.rules) do
        flatten_rules(rule, "", flattened_rules)
    end
    
    ngx.log(ngx.NOTICE, "Flattened ", #flattened_rules, " rules")
    
    -- 排序规则
    flattened_rules = sort_rules(flattened_rules)
    
    -- 序列化并存储到共享内存
    local rules_json = utils.json_encode(flattened_rules)
    if not rules_json then
        return nil, "Failed to encode rules to JSON"
    end
    
    local rbac_rules = ngx.shared.rbac_rules
    local success, err, forcible = rbac_rules:set("rules", rules_json)
    
    if not success then
        return nil, "Failed to store rules in shared memory: " .. tostring(err)
    end
    
    if forcible then
        ngx.log(ngx.WARN, "Shared memory is full, some old data was evicted")
    end
    
    -- 记录规则摘要
    local summary = {}
    for i, rule in ipairs(flattened_rules) do
        if i <= 10 then  -- 只记录前10条
            table.insert(summary, string.format(
                "  [%d] %s %s -> %s (org=%s, specificity=%d)",
                i,
                table.concat(rule.methods, ","),
                rule.path,
                rule.policy,
                rule.org,
                rule.specificity
            ))
        end
    end
    
    ngx.log(ngx.NOTICE, "Top rules:\n", table.concat(summary, "\n"))
    ngx.log(ngx.NOTICE, "Successfully loaded ", #flattened_rules, " rules")
    
    return true
end

-- 获取加载的规则 (用于调试)
-- @return: 规则数组或 nil
function _M.get_rules()
    local rbac_rules = ngx.shared.rbac_rules
    local rules_json = rbac_rules:get("rules")
    
    if not rules_json then
        return nil
    end
    
    return utils.json_decode(rules_json)
end

-- 重新加载规则 (热更新)
-- @param config_path: 配置文件路径
-- @return: 成功返回 true,失败返回 nil 和错误信息
function _M.reload_rules(config_path)
    ngx.log(ngx.NOTICE, "Reloading rules...")
    return _M.load_rules(config_path)
end

return _M
