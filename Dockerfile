# Dockerfile for OpenResty API Gateway
FROM openresty/openresty:1.21.4.1-alpine

LABEL maintainer="API Gateway Team"
LABEL description="OpenResty-based API Gateway with RBAC support"

# 安装依赖
RUN apk add --no-cache \
    curl \
    vim \
    && mkdir -p /usr/local/openresty/lua

# 安装 Lua 依赖库
RUN /usr/local/openresty/luajit/bin/luarocks install lua-resty-jwt \
    && /usr/local/openresty/luajit/bin/luarocks install lua-resty-http \
    && /usr/local/openresty/luajit/bin/luarocks install lyaml

# 复制 Lua 脚本
COPY lua/ /usr/local/openresty/lua/

# 创建日志目录
RUN mkdir -p /var/log/nginx

# 暴露端口
EXPOSE 80

# 健康检查
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
    CMD curl -f http://localhost/healthz || exit 1

# 启动命令
CMD ["/usr/local/openresty/bin/openresty", "-g", "daemon off;"]
