-- auth.lua
-- 鉴权主逻辑 - 执行完整的鉴权流程

local _M = {}
local utils = require("utils")
local rule_matcher = require("rule_matcher")
local jwt_validator = require("jwt_validator")

-- 返回 JSON 错误响应
-- @param status: HTTP 状态码
-- @param message: 错误消息
-- @param details: 详细信息 (可选)
local function return_error(status, message, details)
    ngx.status = status
    ngx.header["Content-Type"] = "application/json"
    
    local error_response = {
        error = message,
        status = status,
        path = ngx.var.uri,
        timestamp = ngx.time()
    }
    
    if details then
        error_response.details = details
    end
    
    ngx.say(utils.json_encode(error_response))
    ngx.exit(status)
end

-- 验证组织权限
-- @param user_org: 用户所属组织
-- @param required_org: 规则要求的组织
-- @return: 是否通过验证
local function validate_organization(user_org, required_org)
    -- 如果规则配置为 public,跳过组织校验
    if required_org == "public" then
        ngx.log(ngx.DEBUG, "Organization check skipped (public)")
        return true
    end
    
    -- 检查用户组织是否匹配
    if not user_org then
        ngx.log(ngx.WARN, "User has no organization")
        return false
    end
    
    if user_org ~= required_org then
        ngx.log(ngx.WARN, "Organization mismatch: user=", user_org, 
                ", required=", required_org)
        return false
    end
    
    ngx.log(ngx.DEBUG, "Organization validated: ", user_org)
    return true
end

-- 验证角色权限
-- @param user_roles: 用户角色列表
-- @param required_roles: 规则要求的角色列表
-- @return: 是否通过验证
local function validate_roles(user_roles, required_roles)
    if not required_roles or #required_roles == 0 then
        ngx.log(ngx.DEBUG, "No role requirements")
        return true
    end
    
    if not user_roles or #user_roles == 0 then
        ngx.log(ngx.WARN, "User has no roles")
        return false
    end
    
    -- 检查角色交集
    local has_required_role = utils.has_intersection(user_roles, required_roles)
    
    if not has_required_role then
        ngx.log(ngx.WARN, "Role mismatch: user roles=[", 
                table.concat(user_roles, ","), "], required=[",
                table.concat(required_roles, ","), "]")
        return false
    end
    
    ngx.log(ngx.DEBUG, "Role validated")
    return true
end

-- 主鉴权函数
function _M.check_access()
    local uri = ngx.var.uri
    local method = ngx.var.request_method
    
    ngx.log(ngx.INFO, "Processing request: ", method, " ", uri)
    
    -- 步骤1: 查找匹配的规则
    local rule, err = rule_matcher.find_rule(uri, method)
    
    if not rule then
        ngx.log(ngx.WARN, "No matching rule for: ", method, " ", uri)
        return_error(404, "Not Found", "No matching route")
        return
    end
    
    ngx.log(ngx.INFO, "Matched rule: policy=", rule.policy, 
            ", org=", rule.org, ", path=", rule.path)
    
    -- 步骤2: 根据策略类型处理
    local policy = rule.policy
    
    -- 策略: public - 直接放行
    if policy == "public" then
        ngx.log(ngx.INFO, "Public access granted")
        return  -- 放行
    end
    
    -- 策略: authenticated 或 rbac - 需要 JWT 验证
    if policy == "authenticated" or policy == "rbac" then
        -- 提取 JWT Token
        local auth_header = ngx.var.http_authorization
        local token = utils.extract_jwt(auth_header)
        
        if not token then
            ngx.log(ngx.WARN, "No JWT token provided")
            return_error(401, "Unauthorized", "Missing or invalid authorization header")
            return
        end
        
        -- 验证 JWT 并提取用户信息
        local user_info, jwt_err = jwt_validator.verify_and_extract(token)
        
        if not user_info then
            ngx.log(ngx.WARN, "JWT validation failed: ", jwt_err)
            return_error(401, "Unauthorized", jwt_err)
            return
        end
        
        ngx.log(ngx.INFO, "User authenticated: ", user_info.user_id)
        
        -- 步骤3: 验证组织权限
        local org_valid = validate_organization(user_info.org, rule.org)
        
        if not org_valid then
            ngx.log(ngx.WARN, "Organization validation failed")
            return_error(403, "Forbidden", "Access denied: organization mismatch")
            return
        end
        
        -- 步骤4: RBAC 策略需要额外验证角色
        if policy == "rbac" then
            local role_valid = validate_roles(user_info.roles, rule.required_roles)
            
            if not role_valid then
                ngx.log(ngx.WARN, "Role validation failed")
                return_error(403, "Forbidden", "Access denied: insufficient permissions")
                return
            end
        end
        
        -- 设置上下文变量 (传递给后端)
        ngx.var.user_id = user_info.user_id
        ngx.var.user_org = user_info.org or ""
        
        -- 添加自定义头传递给后端
        ngx.req.set_header("X-User-ID", user_info.user_id)
        ngx.req.set_header("X-User-Org", user_info.org or "")
        ngx.req.set_header("X-User-Roles", table.concat(user_info.roles or {}, ","))
        
        ngx.log(ngx.INFO, "Access granted for user: ", user_info.user_id)
        return  -- 放行
    end
    
    -- 未知策略类型
    ngx.log(ngx.ERR, "Unknown policy type: ", policy)
    return_error(500, "Internal Server Error", "Invalid policy configuration")
end

-- 调试端点: 显示当前请求的匹配规则
function _M.debug_rule()
    local uri = ngx.var.uri
    local method = ngx.var.request_method
    
    local rule_details, err = rule_matcher.get_rule_details(uri, method)
    
    if not rule_details then
        ngx.status = 404
        ngx.say(utils.json_encode({error = err}))
        return
    end
    
    ngx.header["Content-Type"] = "application/json"
    ngx.say(rule_details)
end

-- 调试端点: 显示规则统计
function _M.debug_stats()
    local stats = rule_matcher.get_stats()
    
    ngx.header["Content-Type"] = "application/json"
    ngx.say(utils.json_encode(stats))
end

return _M
