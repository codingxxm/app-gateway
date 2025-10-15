# Build script for creating custom OpenResty image

BUILD_VERSION=${1:-v1.0}
REGISTRY=${REGISTRY:-your-registry}
IMAGE_NAME="openresty-gateway"

echo "Building OpenResty Gateway Image"
echo "Version: $BUILD_VERSION"
echo "Registry: $REGISTRY"
echo ""

# Build the Docker image
docker build -t $REGISTRY/$IMAGE_NAME:$BUILD_VERSION .

if [ $? -eq 0 ]; then
    echo ""
    echo "✓ Build successful!"
    echo ""
    echo "To push the image:"
    echo "  docker push $REGISTRY/$IMAGE_NAME:$BUILD_VERSION"
    echo ""
    echo "To run locally:"
    echo "  docker run -p 8080:80 -v \$(pwd)/conf:/etc/nginx $REGISTRY/$IMAGE_NAME:$BUILD_VERSION"
else
    echo "✗ Build failed!"
    exit 1
fi
