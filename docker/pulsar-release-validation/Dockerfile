ARG BASE_IMAGE_TAG=latest

FROM lhotari/pulsar-release-validation-base:${BASE_IMAGE_TAG} AS repo-cache-builder

# Prime the Maven repository cache for Pulsar 4.x releases, which build with Maven
RUN --mount=type=cache,target=/root/.m2,id=maven-cache /bin/bash <<'EOS'
source "${SDKMAN_DIR}/bin/sdkman-init.sh"
sdk use java 21
cd /tmp
git clone --depth=1 --branch branch-4.0 https://github.com/apache/pulsar pulsar-maven
cd pulsar-maven
echo "Downloading maven dependencies"
mvn -B -fn -ntp -T 1C dependency:go-offline
# Copy the cache contents to a location in the filesystem
mkdir -p /repo-cache/m2
cp -r /root/.m2/* /repo-cache/m2/
EOS

# Prime the Gradle wrapper distribution and dependency cache for Pulsar 5.x releases
RUN --mount=type=cache,target=/root/.gradle,id=gradle-cache /bin/bash <<'EOS'
source "${SDKMAN_DIR}/bin/sdkman-init.sh"
sdk use java 21
cd /tmp
git clone --depth=1 https://github.com/apache/pulsar pulsar-gradle
cd pulsar-gradle
echo "Downloading Gradle wrapper distribution and dependencies"
./gradlew --no-daemon --console=plain assemble
# Copy the cache contents to a location in the filesystem
mkdir -p /repo-cache/gradle
cp -a /root/.gradle/. /repo-cache/gradle/
rm -rf /repo-cache/gradle/daemon
EOS

FROM lhotari/pulsar-release-validation-base:${BASE_IMAGE_TAG}
COPY --from=repo-cache /repo-cache/m2 /root/.m2
COPY --from=repo-cache /repo-cache/gradle /root/.gradle
