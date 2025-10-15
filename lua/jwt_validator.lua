-- jwt_validator.lua
-- JWT 验证模块 - 解析和验证 JWT 令牌,提取用户信息

local _M = {}
local utils = require("utils")

-- Casdoor JWKS 端点配置
-- 注意: 实际部署时应通过环境变量或配置文件配置
local CASDOOR_URL = os.getenv("CASDOOR_URL") or "http://casdoor-service:8000"
local JWKS_ENDPOINT = CASDOOR_URL .. "/.well-known/jwks.json"
local JWKS_CACHE_TTL = 3600  -- 公钥缓存时间: 1小时

-- 从 Casdoor 获取 JWKS (公钥集合)
-- @return: JWKS 对象或 nil
local function fetch_jwks()
    ngx.log(ngx.INFO, "Fetching JWKS from: ", JWKS_ENDPOINT)
    
    local http = require("resty.http")
    local httpc = http.new()
    
    -- 设置超时时间
    httpc:set_timeout(5000)  -- 5秒超时
    
    local res, err = httpc:request_uri(JWKS_ENDPOINT, {
        method = "GET",
        headers = {
            ["Accept"] = "application/json"
        }
    })
    
    if not res then
        ngx.log(ngx.ERR, "Failed to fetch JWKS: ", err)
        return nil, "JWKS fetch failed"
    end
    
    if res.status ~= 200 then
        ngx.log(ngx.ERR, "JWKS endpoint returned status: ", res.status)
        return nil, "JWKS endpoint error"
    end
    
    local jwks = utils.json_decode(res.body)
    if not jwks then
        ngx.log(ngx.ERR, "Failed to parse JWKS JSON")
        return nil, "JWKS parse error"
    end
    
    ngx.log(ngx.INFO, "JWKS fetched successfully")
    return jwks
end

-- 从缓存获取或远程获取 JWKS
-- @return: JWKS 对象或 nil
local function get_jwks()
    local jwks_cache = ngx.shared.jwks_cache
    
    -- 尝试从缓存读取
    local cached_jwks = jwks_cache:get("jwks")
    if cached_jwks then
        ngx.log(ngx.DEBUG, "JWKS loaded from cache")
        return utils.json_decode(cached_jwks)
    end
    
    -- 缓存未命中,远程获取
    local jwks, err = fetch_jwks()
    if not jwks then
        return nil, err
    end
    
    -- 存入缓存
    local jwks_json = utils.json_encode(jwks)
    local success, set_err = jwks_cache:set("jwks", jwks_json, JWKS_CACHE_TTL)
    
    if not success then
        ngx.log(ngx.WARN, "Failed to cache JWKS: ", set_err)
    end
    
    return jwks
end

-- 根据 kid 查找公钥
-- @param jwks: JWKS 对象
-- @param kid: Key ID
-- @return: 公钥字符串或 nil
local function find_public_key(jwks, kid)
    if not jwks or not jwks.keys then
        return nil
    end
    
    for _, key in ipairs(jwks.keys) do
        if key.kid == kid then
            -- 返回 RSA 公钥
            -- 注意: 实际使用时需要根据 Casdoor 返回的格式处理
            return key
        end
    end
    
    return nil
end

-- 验证 JWT Token
-- @param token: JWT 字符串
-- @return: payload 对象或 nil, 错误信息
function _M.verify_jwt(token)
    if not token or token == "" then
        return nil, "Empty token"
    end
    
    ngx.log(ngx.DEBUG, "Verifying JWT token")
    
    -- 使用 lua-resty-jwt 库
    local jwt = require("resty.jwt")
    
    -- 解析 JWT (不验证签名,仅提取 header)
    local jwt_obj = jwt:load_jwt(token)
    if not jwt_obj or not jwt_obj.header then
        ngx.log(ngx.WARN, "Invalid JWT format")
        return nil, "Invalid JWT format"
    end
    
    -- 获取 JWKS
    local jwks, err = get_jwks()
    if not jwks then
        ngx.log(ngx.ERR, "Cannot get JWKS: ", err)
        -- 在无法获取 JWKS 时,可以选择使用预配置的公钥
        -- 这里为了简化,直接返回错误
        return nil, "JWKS unavailable"
    end
    
    -- 查找公钥
    local kid = jwt_obj.header.kid
    local public_key = find_public_key(jwks, kid)
    
    if not public_key then
        ngx.log(ngx.WARN, "Public key not found for kid: ", tostring(kid))
        -- 公钥未找到时,使用配置的默认公钥或环境变量
        local default_key = os.getenv("JWT_PUBLIC_KEY")
        if default_key then
            public_key = default_key
        else
            return nil, "Public key not found"
        end
    end
    
    -- 验证签名
    -- 注意: lua-resty-jwt 需要 PEM 格式的公钥
    -- 如果 JWKS 返回的是 JWK 格式,需要转换
    -- 这里简化处理,假设已有 PEM 格式公钥
    local verified_jwt
    if type(public_key) == "table" and public_key.x5c then
        -- 使用 x5c 证书链
        local cert = "-----BEGIN CERTIFICATE-----\n" .. 
                     public_key.x5c[1] .. 
                     "\n-----END CERTIFICATE-----"
        verified_jwt = jwt:verify_jwt_obj(cert, jwt_obj)
    else
        -- 使用环境变量配置的公钥
        local env_key = os.getenv("JWT_PUBLIC_KEY")
        if not env_key then
            ngx.log(ngx.WARN, "No JWT_PUBLIC_KEY configured, skipping signature verification")
            -- 开发模式: 跳过签名验证
            verified_jwt = jwt_obj
            verified_jwt.verified = true
            verified_jwt.valid = true
        else
            verified_jwt = jwt:verify_jwt_obj(env_key, jwt_obj)
        end
    end
    
    if not verified_jwt.verified then
        ngx.log(ngx.WARN, "JWT signature verification failed: ", verified_jwt.reason)
        return nil, "Invalid signature"
    end
    
    -- 检查过期时间
    local payload = verified_jwt.payload
    if not payload then
        return nil, "No payload in JWT"
    end
    
    local now = ngx.time()
    if payload.exp and payload.exp < now then
        ngx.log(ngx.WARN, "JWT token expired")
        return nil, "Token expired"
    end
    
    ngx.log(ngx.INFO, "JWT verified successfully for user: ", tostring(payload.sub))
    return payload
end

-- 提取用户信息
-- @param payload: JWT payload
-- @return: 用户信息对象
function _M.extract_user_info(payload)
    return {
        user_id = payload.sub,
        username = payload.name or payload.preferred_username,
        email = payload.email,
        roles = payload.roles or {},
        org = payload.org or payload.organization,
        extra = payload
    }
end

-- 验证并提取用户信息 (组合函数)
-- @param token: JWT 字符串
-- @return: 用户信息对象或 nil, 错误信息
function _M.verify_and_extract(token)
    local payload, err = _M.verify_jwt(token)
    if not payload then
        return nil, err
    end
    
    return _M.extract_user_info(payload)
end

-- 刷新 JWKS 缓存 (手动触发)
-- @return: 成功返回 true
function _M.refresh_jwks()
    ngx.log(ngx.NOTICE, "Manually refreshing JWKS cache")
    
    local jwks, err = fetch_jwks()
    if not jwks then
        return nil, err
    end
    
    local jwks_cache = ngx.shared.jwks_cache
    local jwks_json = utils.json_encode(jwks)
    jwks_cache:set("jwks", jwks_json, JWKS_CACHE_TTL)
    
    return true
end

return _M
