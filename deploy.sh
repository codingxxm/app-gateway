#!/bin/bash
# 部署脚本

set -e

echo "=== OpenResty API Gateway 部署脚本 ==="

# 配置变量
NAMESPACE=${NAMESPACE:-default}
IMAGE_TAG=${IMAGE_TAG:-v1.0}
REGISTRY=${REGISTRY:-your-registry}

echo "部署配置:"
echo "  Namespace: $NAMESPACE"
echo "  Image Tag: $IMAGE_TAG"
echo "  Registry: $REGISTRY"
echo ""

# 检查 kubectl
if ! command -v kubectl &> /dev/null; then
    echo "错误: kubectl 未安装"
    exit 1
fi

# 检查集群连接
if ! kubectl cluster-info &> /dev/null; then
    echo "错误: 无法连接到 Kubernetes 集群"
    exit 1
fi

echo "步骤 1: 创建 ConfigMaps..."
kubectl apply -f k8s/configmap-nginx.yaml -n $NAMESPACE
kubectl apply -f k8s/configmap-rules.yaml -n $NAMESPACE
kubectl apply -f k8s/configmap-secrets.yaml -n $NAMESPACE
kubectl apply -f k8s/configmap-lua.yaml -n $NAMESPACE
echo "✓ ConfigMaps 创建成功"

echo ""
echo "步骤 2: 部署应用..."
kubectl apply -f k8s/deployment.yaml -n $NAMESPACE
echo "✓ Deployment 创建成功"

echo ""
echo "步骤 3: 创建 Service..."
kubectl apply -f k8s/service.yaml -n $NAMESPACE
echo "✓ Service 创建成功"

echo ""
echo "步骤 4: 等待 Pod 就绪..."
kubectl wait --for=condition=ready pod -l app=openresty-gateway -n $NAMESPACE --timeout=120s
echo "✓ Pod 就绪"

echo ""
echo "步骤 5: 验证部署..."
PODS=$(kubectl get pods -l app=openresty-gateway -n $NAMESPACE -o jsonpath='{.items[*].metadata.name}')
echo "运行中的 Pods: $PODS"

for POD in $PODS; do
    echo "检查 Pod: $POD"
    kubectl logs $POD -n $NAMESPACE --tail=10 | grep -i "rules loaded" || echo "  警告: 未找到规则加载日志"
done

echo ""
echo "=== 部署完成 ==="
echo ""
echo "使用以下命令测试:"
echo "  kubectl port-forward svc/openresty-gateway 8080:80 -n $NAMESPACE"
echo "  curl http://localhost:8080/healthz"
echo ""
echo "查看日志:"
echo "  kubectl logs -f -l app=openresty-gateway -n $NAMESPACE"
