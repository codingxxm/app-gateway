-- rule_matcher.lua
-- 规则匹配引擎 - 根据请求路径和方法匹配最佳策略

local _M = {}
local utils = require("utils")

-- 从共享内存加载规则
-- @return: 规则数组或 nil
local function load_rules_from_cache()
    local rbac_rules = ngx.shared.rbac_rules
    local rules_json = rbac_rules:get("rules")
    
    if not rules_json then
        ngx.log(ngx.ERR, "No rules found in shared memory")
        return nil
    end
    
    local rules = utils.json_decode(rules_json)
    if not rules then
        ngx.log(ngx.ERR, "Failed to decode rules from JSON")
        return nil
    end
    
    return rules
end

-- 查找匹配的规则
-- @param uri: 请求URI
-- @param method: HTTP方法
-- @return: 匹配的规则对象或 nil
function _M.find_rule(uri, method)
    -- 加载规则
    local rules = load_rules_from_cache()
    if not rules then
        ngx.log(ngx.ERR, "Cannot load rules from cache")
        return nil, "No rules available"
    end
    
    -- 标准化 URI (移除查询字符串)
    local path = uri
    local query_pos = path:find("?", 1, true)
    if query_pos then
        path = path:sub(1, query_pos - 1)
    end
    
    ngx.log(ngx.DEBUG, "Matching path: ", path, ", method: ", method)
    
    -- 遍历规则 (已按优先级排序)
    for i, rule in ipairs(rules) do
        -- 检查路径匹配
        local path_matched = utils.path_match(rule.path, path)
        
        if path_matched then
            ngx.log(ngx.DEBUG, "Path matched with rule #", i, ": ", rule.path)
            
            -- 检查方法匹配
            local method_matched = utils.method_match(rule.methods, method)
            
            if method_matched then
                ngx.log(ngx.INFO, "Rule matched: ", rule.path, " [", 
                        table.concat(rule.methods, ","), "] -> ", rule.policy)
                return rule
            else
                ngx.log(ngx.DEBUG, "Method not matched: ", method, 
                        " not in [", table.concat(rule.methods, ","), "]")
            end
        end
    end
    
    -- 没有找到匹配的规则
    ngx.log(ngx.WARN, "No rule matched for: ", method, " ", path)
    return nil, "No matching rule found"
end

-- 获取规则详情 (调试用)
-- @param uri: 请求URI
-- @param method: HTTP方法
-- @return: 规则详情字符串
function _M.get_rule_details(uri, method)
    local rule, err = _M.find_rule(uri, method)
    
    if not rule then
        return nil, err
    end
    
    local details = {
        path = rule.path,
        methods = rule.methods,
        policy = rule.policy,
        org = rule.org,
        required_roles = rule.required_roles,
        specificity = rule.specificity
    }
    
    return utils.json_encode(details)
end

-- 批量测试规则匹配 (调试工具)
-- @param test_cases: 测试用例数组 [{uri, method}, ...]
-- @return: 测试结果数组
function _M.test_rules(test_cases)
    local results = {}
    
    for _, test_case in ipairs(test_cases) do
        local rule, err = _M.find_rule(test_case.uri, test_case.method)
        
        local result = {
            uri = test_case.uri,
            method = test_case.method,
            matched = rule ~= nil,
            error = err
        }
        
        if rule then
            result.rule = {
                path = rule.path,
                policy = rule.policy,
                org = rule.org
            }
        end
        
        table.insert(results, result)
    end
    
    return results
end

-- 获取所有规则统计
-- @return: 统计信息表
function _M.get_stats()
    local rules = load_rules_from_cache()
    
    if not rules then
        return {
            total = 0,
            error = "No rules loaded"
        }
    end
    
    local stats = {
        total = #rules,
        by_policy = {},
        by_org = {}
    }
    
    for _, rule in ipairs(rules) do
        -- 按策略统计
        local policy = rule.policy
        stats.by_policy[policy] = (stats.by_policy[policy] or 0) + 1
        
        -- 按组织统计
        local org = rule.org
        stats.by_org[org] = (stats.by_org[org] or 0) + 1
    end
    
    return stats
end

return _M
