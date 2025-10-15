# OpenResty + Lua 轻量级 API 网关架构设计文档

## 1. 设计目标

- 支持私有化部署，无外部依赖（除 Redis 可选）
- 配置驱动：通过 YAML 定义 API 访问策略
- 启动时加载配置到内存，运行时零 I/O（除 JWT 验证公钥）
- 高并发下低延迟鉴权（<1ms）
- 支持策略覆盖：精确路径 > 通配路径

---

## 2. 整体架构图

```text
+---------------------+
|     Client          |
|  Authorization: Bearer <JWT> |
+----------+----------+
           |
           v
+---------------------+
|   OpenResty Gateway |
|  (Nginx + Lua)      |
|                     |
|  ┌───────────────┐  |
|  │ access_by_lua │<─┼── JWT 验证 + 角色提取 + 组织提取
|  └───────┬───────┘  |
|          │          |
|  ┌───────▼───────┐  |
|  │ Rule Engine   │<─┼── 内存规则匹配
|  │ (in-memory)   │  |
|  └───────┬───────┘  |
|          │ allow/deny
|          ▼          |
|  ┌───────────────┐  |
|  │ Proxy to      │  |
|  │ Backend       │  |
|  └───────────────┘  |
+---------------------+
```

## 3.配置文件设计
### 3.1 配置结构（支持嵌套分组，子项为绝对路径）
```yaml
rules:
  # 公共接口：默认开放
  - path: /public/**
    methods: ["GET"]
    policy: "public"
    org: "public"
    sub:
      # 覆盖：某些公共接口需登录
      - path: /public/special/report
        methods: ["GET"]
        policy: "authenticated"
      # 覆盖：需特定角色
      - path: /public/admin/status
        methods: ["GET"]
        policy: "rbac"
        required_roles: ["monitor"]

  # 内部 API：默认需登录
  - path: /api/**
    methods: ["*"]
    policy: "authenticated"
    org: "aws"
    sub:
      - path: /api/admin/users
        methods: ["DELETE"]
        policy: "rbac"
        required_roles: ["super-admin", "admin"]
```

### 3.2 类型说明

#### 策略类型
|  策略类型   | 行为  |
|  ----  | ----  |
| public  | 无需 JWT，直接放行 |
| authenticated  | 需有效 JWT，不检查角色 |
| rbac  | 需有效 JWT + 用户角色 ∈ required_roles |


#### 组织类型
|  组织类型   | 行为  |
|  ----  | ----  |
| public  | 无需校验组织(租户) |
| 非 public  | 需校验是否在某个组织内(是否为某租户) |

## 4. 启动加载流程
### 4.1 加载时机
- 在 init_worker_by_lua_block 阶段加载（每个 worker 进程独立加载一次）
- 或在 init_by_lua_block + lua_shared_dict（多 worker 共享）
> ✅ 推荐：init_by_lua_block + lua_shared_dict，避免重复加载 


### 4.2 加载流程（伪代码）
```lua
-- init_by_lua_block
local rules = load_yaml("conf/rules.yaml")
local flat_rules = flatten_nested_rules(rules)  -- 展开 sub
local sorted_rules = sort_by_specificity(flat_rules)  -- 精确路径优先
local trie = build_path_trie(sorted_rules)      -- 可选：构建 Trie 树加速匹配

-- 存入共享内存
local dict = ngx.shared.rbac_rules
dict:set("rules_trie", cjson.encode(trie))
dict:set("loaded_at", ngx.time())
```

## 5. 内存数据结构设计（高性能匹配）
### 方案 A：排序数组 + 顺序匹配（简单高效）
- 数据结构：{ rule1, rule2, ... }（已按 specificity 降序排列）
- 匹配：遍历，第一个 path_matches(rule.path, request.path) 且 method in rule.methods 的即命中
- 适用：规则数 < 1000，性能足够（Lua 循环极快）

### 方案 B：Trie 树（前缀树）（极致性能）
- 将路径 /api/user/profile 拆为 ["api", "user", "profile"]
- 构建 Trie，支持通配符 * 节点
- 匹配复杂度：O(路径段数)
- 适用：规则数 > 1000 或对延迟极度敏感
> ✅ 推荐初期用 方案 A，简单可靠；后期可升级 Trie 


## 6. API 鉴权执行流程
### 6.1 触发时机
- 每个请求进入 location / 时，执行 access_by_lua_block

### 6.2 鉴权流程（伪代码）
```lua
function access()
  -- 1. 获取请求路径和方法
  local path = ngx.var.uri
  local method = ngx.var.request_method

  -- 2. 查找匹配规则
  local rule = find_matching_rule(path, method)  -- 从内存规则中查找


  -- 3. 根据策略处理
  if rule.policy == "public" then
    return  -- 放行
  end
  -- todo:需要完善对组织(租户)的鉴权，因为有些 api 可能不仅需要登录，还需要属于某个组织(租户)，某些 api 在登录且符合角色的基础上，可能还需要属于某个组织(租户)

  -- 4. 提取并验证 JWT
  local auth_header = ngx.var.http_authorization
  if not auth_header or not starts_with(auth_header, "Bearer ") then
    ngx.exit(401)
  end

  local jwt_token = substring(auth_header, 8)
  local jwt_payload = verify_jwt(jwt_token)  -- 使用 Casdoor 公钥（RS256）
  if not jwt_payload then
    ngx.exit(401)
  end

  -- 5. RBAC 检查（仅 rbac 策略）
  if rule.policy == "rbac" then
    local user_roles = jwt_payload.roles or {}
    if not has_intersection(user_roles, rule.required_roles) then
      ngx.exit(403)
    end
  end

  -- 6. 放行
  ngx.log(ngx.DEBUG, "Access granted for ", path)
end
```

## 7. JWT 验证说明
- 使用 lua-resty-jwt
- 公钥来源：Casdoor 的 JWKS（/.well-known/jwks.json）
- 公钥可启动时加载到内存，或定期刷新（非必需，因公钥长期有效）

## 8. 部署与更新
这个项目会在k8s环境下启动，本项目中可独立维护rules.yaml，但是也要有对应 configmap.yaml，里面的内容应该和rules.yaml。后续更新配置，就更新 configmap.yaml，就能生效。

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: dac-openresty-prod
  namespace: osplatform
spec:
  replicas: 1
  selector:
    matchLabels:
      app: dac-openresty-prod
  template:
    metadata:
      labels:
        app: dac-openresty-prod
    spec:
      containers:
        - name: openresty
          image: harbor.biomap-int.com/onesystem/openresty:1.1
          ports:
            - containerPort: 80
              protocol: TCP
              name: http
          resources:
            requests:
              memory: "512Mi"
              cpu: "100m"
            limits:
              memory: "1Gi"
              cpu: "500m"
          volumeMounts:
            # 挂载 Nginx 配置文件目录
            - name: openresty-conf
              mountPath: /etc/nginx/conf.d
              readOnly: true
            # 挂载 Lua 脚本目录
            - name: openresty-lua
              mountPath: /usr/local/openresty/lua
              readOnly: true
      nodeSelector:
        app: onesystem-xtrimo
      tolerations:
        - effect: NoSchedule
          key: role
          operator: Equal
          value: onesystem-xtrimo
      volumes:
        # 定义 conf.d 目录的挂载
        - name: openresty-conf
          hostPath:
            path: /nfs_beijing_os/onesystem/deployment/data-agent-controller/prod/openresty/conf.d
            type: Directory
        # 定义 lua 目录的挂载
        - name: openresty-lua
          hostPath:
            path: /nfs_beijing_os/onesystem/deployment/data-agent-controller/prod/openresty/lua
            type: Directory
```
> 这是之前某个 openresty 的部署配置，大概就是把可变的代码文件和配置外部注入进去，这样会灵活些。所以你的实现需要延续，代码和配置可以外挂。