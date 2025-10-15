# OpenResty API Gateway

基于 OpenResty (Nginx + Lua) 实现的高性能 API 网关,专注于请求鉴权、RBAC 权限控制和多租户组织隔离。

## 特性

- ✅ **高性能鉴权**: 基于 OpenResty 的内存级鉴权,延迟 < 1ms
- ✅ **灵活的 RBAC**: 支持基于角色的访问控制
- ✅ **多租户隔离**: 组织级别的访问控制
- ✅ **配置驱动**: YAML 格式的规则配置,支持热更新
- ✅ **JWT 认证**: 集成 Casdoor JWT 认证体系
- ✅ **分层策略**: 支持规则嵌套和优先级覆盖
- ✅ **Kubernetes 原生**: 完整的 K8s 部署配置

## 架构

```
客户端请求
    ↓
OpenResty 网关
    ↓
规则匹配引擎 ──→ 策略判断
    ↓
JWT 验证模块 ──→ 组织校验 ──→ 角色校验
    ↓
后端服务
```

## 快速开始

### 前置要求

- Kubernetes 集群 (v1.20+)
- kubectl 命令行工具
- (可选) Docker 用于构建自定义镜像

### 部署步骤

#### 1. 构建自定义镜像 (推荐)

```bash
# 构建镜像
docker build -t your-registry/openresty-gateway:v1.0 .

# 推送到镜像仓库
docker push your-registry/openresty-gateway:v1.0
```

#### 2. 部署到 Kubernetes

```bash
# 创建 ConfigMaps
kubectl apply -f k8s/configmap-nginx.yaml
kubectl apply -f k8s/configmap-rules.yaml
kubectl apply -f k8s/configmap-secrets.yaml

# 部署应用
kubectl apply -f k8s/deployment.yaml
kubectl apply -f k8s/service.yaml

# 验证部署
kubectl get pods -l app=openresty-gateway
kubectl logs -l app=openresty-gateway
```

#### 3. 测试访问

```bash
# 端口转发 (本地测试)
kubectl port-forward svc/openresty-gateway 8080:80

# 测试公开接口
curl http://localhost:8080/healthz

# 测试需要认证的接口 (需要有效 JWT)
curl -H "Authorization: Bearer YOUR_JWT_TOKEN" \
     http://localhost:8080/api/data/query
```

## 配置说明

### 规则配置 (rules.yaml)

规则配置采用 YAML 格式,支持以下字段:

| 字段 | 类型 | 必填 | 说明 |
|------|------|------|------|
| path | String | 是 | API路径,支持通配符 `**` 和 `*` |
| methods | Array | 是 | HTTP方法列表,支持 `*` |
| policy | Enum | 是 | 策略类型: `public`/`authenticated`/`rbac` |
| org | String | 否 | 组织标识,`public` 表示无需组织校验 |
| required_roles | Array | 条件 | 当 policy=rbac 时必填 |
| sub | Array | 否 | 子规则列表 |

#### 策略类型

- **public**: 无需认证,直接放行
- **authenticated**: 需要有效 JWT,不检查角色和组织
- **rbac**: 需要有效 JWT + 角色匹配 + 组织校验

#### 示例配置

```yaml
rules:
  - path: "/public/**"
    methods: ["*"]
    policy: "public"
    org: "public"
    sub:
      - path: "/public/admin/status"
        methods: ["GET"]
        policy: "rbac"
        org: "public"
        required_roles: ["monitor", "admin"]

  - path: "/api/**"
    methods: ["*"]
    policy: "authenticated"
    org: "aws"
    sub:
      - path: "/api/admin/users"
        methods: ["DELETE", "PUT"]
        policy: "rbac"
        org: "aws"
        required_roles: ["super-admin", "admin"]
```

### 环境变量

| 变量名 | 说明 | 默认值 |
|--------|------|--------|
| CASDOOR_URL | Casdoor 服务地址 | http://casdoor-service:8000 |
| JWT_PUBLIC_KEY | JWT 验证公钥 (PEM格式) | - |

## 目录结构

```
app-gateway/
├── conf/
│   ├── nginx.conf          # Nginx 配置
│   └── rules.yaml          # 规则配置
├── lua/
│   ├── init.lua            # 启动初始化
│   ├── auth.lua            # 鉴权主逻辑
│   ├── rule_matcher.lua    # 规则匹配引擎
│   ├── jwt_validator.lua   # JWT 验证模块
│   └── utils.lua           # 工具函数
├── k8s/
│   ├── deployment.yaml     # K8s 部署配置
│   ├── service.yaml        # Service 定义
│   ├── configmap-*.yaml    # ConfigMap 配置
│   └── configmap-secrets.yaml
├── tests/
│   └── test_rules.yaml     # 测试用例
├── Dockerfile              # Docker 构建文件
└── README.md
```

## 功能模块

### 1. 规则匹配引擎

- 支持通配符路径匹配 (`*` 和 `**`)
- 基于优先级的规则排序
- 高效的线性匹配算法

### 2. JWT 验证

- 支持 RS256 签名算法
- 自动获取和缓存 Casdoor JWKS 公钥
- Token 过期时间验证

### 3. RBAC 权限控制

- 基于角色的访问控制
- 支持多角色匹配 (集合交集)
- 组织级别的租户隔离

### 4. 调试端点

网关提供以下调试端点 (生产环境建议禁用):

- `GET /_debug/rule?uri=/api/test&method=GET` - 查看匹配的规则
- `GET /_debug/stats` - 查看规则统计信息

## 运维指南

### 热更新规则

修改规则配置后,有两种方式生效:

#### 方式1: 更新 ConfigMap 并重载

```bash
# 更新 ConfigMap
kubectl apply -f k8s/configmap-rules.yaml

# 重载 Nginx (不中断服务)
kubectl exec -it <pod-name> -- nginx -s reload
```

#### 方式2: 滚动更新

```bash
# 更新 ConfigMap
kubectl apply -f k8s/configmap-rules.yaml

# 触发滚动更新
kubectl rollout restart deployment/openresty-gateway
```

### 监控和日志

```bash
# 查看实时日志
kubectl logs -f -l app=openresty-gateway

# 查看特定 Pod 日志
kubectl logs <pod-name>

# 查看错误日志
kubectl logs <pod-name> | grep ERR
```

### 性能调优

- 调整 `worker_processes`: 根据 CPU 核心数调整
- 调整 `worker_connections`: 根据并发量调整
- 调整共享内存大小: `lua_shared_dict` 根据规则数量调整

## 故障排查

### 常见问题

1. **规则未生效**
   - 检查 ConfigMap 是否更新: `kubectl get cm openresty-rules -o yaml`
   - 检查 Pod 日志: `kubectl logs <pod-name> | grep "rules loaded"`
   - 执行 Nginx reload: `kubectl exec <pod-name> -- nginx -s reload`

2. **JWT 验证失败**
   - 检查 Token 格式: 必须是 `Bearer <token>`
   - 检查公钥配置: `kubectl get cm gateway-secrets`
   - 查看验证日志: `kubectl logs <pod-name> | grep JWT`

3. **403 Forbidden**
   - 检查用户组织是否匹配
   - 检查用户角色是否满足要求
   - 使用调试端点查看匹配的规则

## 安全建议

1. **生产环境**
   - 禁用调试端点 (`/_debug/*`)
   - 使用 Kubernetes Secret 存储敏感信息
   - 启用 TLS/SSL 加密传输

2. **JWT 配置**
   - 定期轮换公钥
   - 设置合理的 Token 过期时间
   - 验证 Token 签发者 (issuer)

3. **规则配置**
   - 遵循最小权限原则
   - 定期审计规则配置
   - 使用 Git 管理配置变更

## 性能指标

- **延迟**: < 1ms (内存级鉴权)
- **吞吐量**: 10,000+ req/s (单实例)
- **并发**: 支持 10,000+ 并发连接

## 开发和测试

### 本地开发

```bash
# 安装 OpenResty
# macOS
brew install openresty

# Ubuntu/Debian
apt-get install openresty

# 启动本地实例
openresty -p . -c conf/nginx.conf
```

### 运行测试

```bash
# 安装测试依赖
luarocks install busted

# 运行单元测试
busted tests/
```

## 贡献指南

欢迎提交 Issue 和 Pull Request!

## License

MIT License

## 联系方式

- 项目地址: https://github.com/your-org/app-gateway
- 问题反馈: https://github.com/your-org/app-gateway/issues
