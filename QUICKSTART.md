# 快速参考指南

## 一分钟快速开始

```bash
# 1. 构建镜像
./build.sh v1.0

# 2. 部署到 Kubernetes
./deploy.sh

# 3. 测试
kubectl port-forward svc/openresty-gateway 8080:80
curl http://localhost:8080/healthz
```

## 常用命令

### 部署管理

```bash
# 查看部署状态
kubectl get pods -l app=openresty-gateway

# 查看日志
kubectl logs -f -l app=openresty-gateway

# 重新加载配置 (不中断服务)
kubectl exec <pod-name> -- nginx -s reload

# 滚动更新
kubectl rollout restart deployment/openresty-gateway
```

### 配置更新

```bash
# 更新规则配置
kubectl apply -f k8s/configmap-rules.yaml

# 更新 Nginx 配置
kubectl apply -f k8s/configmap-nginx.yaml

# 触发重载
kubectl exec <pod-name> -- nginx -s reload
```

### 调试工具

```bash
# 查看规则匹配
curl "http://localhost:8080/_debug/rule?uri=/api/test&method=GET"

# 查看规则统计
curl http://localhost:8080/_debug/stats

# 进入容器
kubectl exec -it <pod-name> -- sh
```

## 规则配置模板

### Public 接口 (无需认证)

```yaml
- path: "/public/**"
  methods: ["*"]
  policy: "public"
  org: "public"
```

### Authenticated 接口 (需要登录)

```yaml
- path: "/api/**"
  methods: ["*"]
  policy: "authenticated"
  org: "aws"  # 或 "public" 表示跨组织
```

### RBAC 接口 (需要特定角色)

```yaml
- path: "/api/admin/**"
  methods: ["DELETE", "PUT"]
  policy: "rbac"
  org: "aws"
  required_roles: ["admin", "super-admin"]
```

## JWT Token 格式

### Header 示例

```bash
Authorization: Bearer eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9...
```

### Payload 字段

```json
{
  "sub": "user-123",
  "name": "John Doe",
  "email": "john@example.com",
  "roles": ["admin", "user"],
  "org": "aws",
  "exp": 1735689600,
  "iat": 1735603200
}
```

## 错误码参考

| 状态码 | 说明 | 解决方案 |
|--------|------|----------|
| 401 | 未认证 | 检查 JWT Token 是否有效 |
| 403 | 无权限 | 检查用户角色或组织是否匹配 |
| 404 | 无匹配规则 | 检查请求路径是否配置规则 |
| 500 | 服务器错误 | 查看 Pod 日志排查 |

## 环境变量

```bash
# Casdoor 服务地址
CASDOOR_URL=http://casdoor-service:8000

# JWT 公钥 (可选,优先从 JWKS 获取)
JWT_PUBLIC_KEY="-----BEGIN PUBLIC KEY-----\n...\n-----END PUBLIC KEY-----"
```

## 性能调优

### Nginx 配置

```nginx
worker_processes auto;              # 自动根据 CPU 核心数
worker_connections 1024;            # 每个 worker 的连接数
keepalive 32;                       # upstream 连接池大小
```

### 共享内存大小

```nginx
lua_shared_dict rbac_rules 10m;     # 规则缓存 (根据规则数量调整)
lua_shared_dict jwks_cache 1m;      # 公钥缓存
lua_shared_dict stats 1m;           # 统计信息
```

## 故障排查清单

- [ ] 检查 Pod 状态: `kubectl get pods`
- [ ] 查看 Pod 日志: `kubectl logs <pod-name>`
- [ ] 验证 ConfigMap: `kubectl get cm -o yaml`
- [ ] 测试健康检查: `curl http://localhost/healthz`
- [ ] 检查规则加载: 查看日志中的 "rules loaded"
- [ ] 验证 JWT: 使用 jwt.io 在线解析
- [ ] 测试规则匹配: 使用 `/_debug/rule` 端点

## 生产环境检查清单

- [ ] 禁用调试端点 (`/_debug/*`)
- [ ] 使用 Secret 存储 JWT 公钥
- [ ] 配置真实的 Casdoor URL
- [ ] 设置合理的资源限制
- [ ] 配置 Ingress TLS
- [ ] 启用日志收集
- [ ] 配置监控告警
- [ ] 备份规则配置
- [ ] 设置多副本 (至少 2 个)
- [ ] 测试滚动更新流程

## 联系和支持

- 📖 完整文档: [README.md](README.md)
- 📋 实施总结: [IMPLEMENTATION.md](IMPLEMENTATION.md)
- 🔧 测试用例: [tests/test_rules.yaml](tests/test_rules.yaml)
