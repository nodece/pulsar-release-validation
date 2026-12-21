#!/bin/bash
# This script is used to validate a Pulsar release candidate
# It semi-automates the validation steps described in the Pulsar release process
# https://pulsar.apache.org/contribute/validate-release-candidate/
# Script supports Linux and MacOS
# Tested with MacOS with the following homebrew packages:
# brew install wget gnupg coreutils jq zip
# In Linux, you will need curl, jq, wget, netcat, zip, gpg packages installed.
# Installing the packages for Ubuntu:
# sudo apt-get install wget gpg netcat-openbsd curl jq zip
# In addition, you will need to have a working docker installation, as well as Java 21 installed.
# Pulsar 5.0 and later build with Gradle using the bundled Gradle wrapper (./gradlew).
# Older Pulsar releases build with Maven and additionally require maven (mvn) to be installed.
# Please check https://pulsar.apache.org/contribute/setup-buildtools/ for installing build tools.
#
# There's also another script that can run this script in a Docker container when docker-in-docker support is available.
# Please see https://github.com/lhotari/pulsar-contributor-toolbox/blob/master/scripts/validate_pulsar_release_in_docker.sh for details.
# In that case you won't have to install all the dependencies on the machine where you run the script.
#
RETRY_CMD="$0 $@"
COMPLETED=0

is_pulsar_5_or_later() {
    local version="$1"
    local major="${version%%.*}"
    [[ "$major" =~ ^[0-9]+$ ]] && (( major >= 5 ))
}

check_java_requirement() {
    local java_version
    if ! java_version=$(java -version 2>&1); then
        echo "Java 21 is required for Pulsar release validation, but 'java -version' failed." >&2
        return 1
    fi
    local java_major
    java_major=$(printf '%s\n' "$java_version" | sed -nE 's/.*version "([0-9]+).*/\1/p' | head -n 1)
    if [[ -z "$java_major" ]]; then
        echo "Unable to determine the Java version from 'java -version' output." >&2
        return 1
    fi
    if [[ "$java_major" != "21" ]]; then
        echo "Java 21 is required for Pulsar release validation. Found: $(printf '%s\n' "$java_version" | head -n 1)" >&2
        echo "Switch to Java 21 (for example: sdk use java 21) and retry." >&2
        return 1
    fi
}

while [[ "$1" =~ ^- && ! "$1" == "--" ]]; do
    case "$1" in
        --local)
            LOCAL=true
            shift
            ;;
        --docker-network=*)
            DOCKER_NETWORK="${1#--docker-network=}"
            shift
            ;;
        --pulsar-image=*)
            PULSAR_IMAGE="${1#--pulsar-image=}"
            shift
            ;;
        --skip-build)
            SKIP_BUILD=true
            shift
            ;;
        *)
            break
            ;;
    esac
done
if [[ "$1" == '--' ]]; then shift; fi

if [[ ! $CHECK_PARAMS ]]; then
    # check if required commands are installed
    required_commands=("wget" "gpg" "nc" "curl" "jq" "java" "docker" "zip")
    for cmd in "${required_commands[@]}"; do
        if ! command -v "$cmd" &> /dev/null; then
            echo "$cmd could not be found. Please install $cmd and retry." >&2
            if [[ "$OSTYPE" == "darwin"* ]]; then
                echo "Tested with MacOS and homebrew."
                echo "Go to https://brew.sh/ and install homebrew then run:"
                echo "brew install wget gnupg coreutils jq zip"
            elif [[ "$OSTYPE" == "linux"* ]]; then
                echo "Tested with Ubuntu with the following packages:"
                echo "sudo apt-get install wget gpg netcat-openbsd curl jq zip"
            else
                echo "Please install $cmd using your package manager"
            fi
            exit 1
        fi
    done
fi

set -e -o pipefail

if [[ ! $LOCAL ]]; then
    VERSION=$1
    CANDIDATE=${2:-"1"}
    WORKING_DIR_PARAM=$3

    if [[ -z "$VERSION" ]]; then
        echo "Usage: $(basename "$0") <version> <candidate> (<working_dir>)"
        exit 1
    fi

    if [[ $CHECK_PARAMS ]]; then
        echo "${WORKING_DIR}"
        exit 0
    fi

    if [[ -z "$WORKING_DIR" ]]; then
        if [[ -z "$WORKING_DIR_PARAM" ]]; then
            WORKING_DIR=$(mktemp -d)
            RETRY_CMD="${RETRY_CMD} ${WORKING_DIR}"
        else
            WORKING_DIR="${WORKING_DIR_PARAM}"
        fi
    elif [[ -z "$WORKING_DIR_PARAM" ]]; then
        # working dir passed in environment variable
        RETRY_CMD="${RETRY_CMD} ${WORKING_DIR}"
    fi

    set -x
    echo "Working directory: $WORKING_DIR"
    cd $WORKING_DIR

    BASE_URL=https://dist.apache.org/repos/dist/dev/pulsar/pulsar-$VERSION-candidate-$CANDIDATE

    check_java_requirement || exit 1

    if is_pulsar_5_or_later "$VERSION"; then
        VERIFY_CASSANDRA_CONNECTOR=false
        echo "Skipping Cassandra connector download and validation: Pulsar 5.0+ no longer ships IO connectors in the main release (PIP-465)."
    else
        VERIFY_CASSANDRA_CONNECTOR=true
    fi

    # Download the release tarballs
    for file in apache-pulsar-$VERSION-bin.tar.gz apache-pulsar-$VERSION-bin.tar.gz.asc \
    apache-pulsar-$VERSION-bin.tar.gz.sha512 apache-pulsar-$VERSION-src.tar.gz apache-pulsar-$VERSION-src.tar.gz.asc \
    apache-pulsar-$VERSION-src.tar.gz.sha512; do
        wget -nv --show-progress --progress=bar:force:noscroll -c $BASE_URL/$file
    done

    if [[ "$VERIFY_CASSANDRA_CONNECTOR" == "true" ]]; then
        for file in pulsar-io-cassandra-$VERSION.nar pulsar-io-cassandra-$VERSION.nar.asc \
        pulsar-io-cassandra-$VERSION.nar.sha512; do
            wget -nv --show-progress --progress=bar:force:noscroll -c $BASE_URL/connectors/$file
        done
    fi

    # Import the Pulsar KEYS
    gpg --import <(curl https://dist.apache.org/repos/dist/release/pulsar/KEYS)

    # Verify the release tarballs
    gpg --verify apache-pulsar-$VERSION-bin.tar.gz.asc
    sha512sum -c apache-pulsar-$VERSION-bin.tar.gz.sha512
    gpg --verify apache-pulsar-$VERSION-src.tar.gz.asc
    sha512sum -c apache-pulsar-$VERSION-src.tar.gz.sha512
    if [[ "$VERIFY_CASSANDRA_CONNECTOR" == "true" ]]; then
        gpg --verify pulsar-io-cassandra-$VERSION.nar.asc
        cat pulsar-io-cassandra-$VERSION.nar.sha512 | sed 's/\.\/connectors\///' | sha512sum -c -
    fi

    if [[ -d apache-pulsar-$VERSION ]]; then
        rm -rf apache-pulsar-$VERSION
    fi

    tar xvf apache-pulsar-$VERSION-bin.tar.gz

    if [[ ! -d apache-pulsar-$VERSION-src ]]; then
        tar xvf apache-pulsar-$VERSION-src.tar.gz
    fi

    PULSAR_SRC_DIR="$PWD/apache-pulsar-$VERSION-src"

    if [[ ! -f "$PULSAR_SRC_DIR/build_ok" && ! $SKIP_BUILD ]]; then
        cd "$PULSAR_SRC_DIR"
        if [[ -f gradlew ]]; then
            echo "Building with Gradle"
            bash ./gradlew --no-daemon --console=plain clean assemble
        else
            if ! command -v mvn &> /dev/null; then
                echo "mvn could not be found. This Pulsar release builds with Maven; please install mvn and retry." >&2
                exit 1
            fi
            echo "Building with Maven"
            mvn -B -ntp -T 1C clean install -DskipTests
        fi
        touch build_ok
        cd ..
    fi

    if [[ "$VERIFY_CASSANDRA_CONNECTOR" == "true" && ! -d apache-pulsar-$VERSION/connectors ]]; then
        mkdir apache-pulsar-$VERSION/connectors
        cp pulsar-io-cassandra-$VERSION.nar apache-pulsar-$VERSION/connectors
    fi

    cd apache-pulsar-$VERSION
else
    DISTFILE=$1
    CASSANDRA_NAR_FILE=$2
    WORKING_DIR=${3:-"${WORKING_DIR}"}

    if [[ ! -f "$DISTFILE" ]]; then
        echo "Usage: $(basename "$0") --local <apache-pulsar-*-bin.tar.gz> [pulsar-io-cassandra-*.nar] (<working_dir>)"
        echo "The Cassandra connector NAR is optional for Pulsar 5.0+."
        exit 1
    fi

    LOCAL_VERSION=$(basename "$DISTFILE" | sed -n 's/^apache-pulsar-\(.*\)-bin\.tar\.gz$/\1/p')
    if is_pulsar_5_or_later "$LOCAL_VERSION"; then
        if [[ -n "$CASSANDRA_NAR_FILE" ]]; then
            if [[ ! -f "$CASSANDRA_NAR_FILE" ]]; then
                echo "Cassandra connector NAR file not found: $CASSANDRA_NAR_FILE" >&2
                exit 1
            fi
            VERIFY_CASSANDRA_CONNECTOR=true
        else
            VERIFY_CASSANDRA_CONNECTOR=false
        fi
    else
        if [[ ! -f "$CASSANDRA_NAR_FILE" ]]; then
            echo "Usage: $(basename "$0") --local <apache-pulsar-*-bin.tar.gz> <pulsar-io-cassandra-*.nar> (<working_dir>)"
            exit 1
        fi
        VERIFY_CASSANDRA_CONNECTOR=true
    fi

    check_java_requirement || exit 1

    if [[ $CHECK_PARAMS ]]; then
        echo "${WORKING_DIR}"
        exit 0
    fi

    if [[ -z "$WORKING_DIR" ]]; then
        WORKING_DIR=$(mktemp -d)
    fi

    set -x
    echo "Working directory: $WORKING_DIR"
    tar zvxf "$DISTFILE" -C "$WORKING_DIR"
    PULSAR_HOME=$(ls -d "$WORKING_DIR"/apache-pulsar-*)
    if [[ "$VERIFY_CASSANDRA_CONNECTOR" == "true" ]]; then
        mkdir -p "$PULSAR_HOME"/connectors
        cp "$CASSANDRA_NAR_FILE" "$PULSAR_HOME"/connectors/
    fi
    cd "$PULSAR_HOME"
fi

kill_processes() {
    set +xe
    if [[ -n "$PULSAR_PID" ]]; then
        kill $PULSAR_PID || true
    fi
    if [[ -n "$PULSAR_CONSUMER_PID" ]]; then
        kill $PULSAR_CONSUMER_PID || true
    fi
    docker rm -f cassandra$$ || true
    if [[ ! $LOCAL ]]; then
        echo "In case of transient errors in validation, you can retry with this command without re-downloading and re-building the release artifacts:"
        echo "$RETRY_CMD"
    else
        echo "In case of transient errors in validation, you can retry with this command:"
        echo "rm -rf $WORKING_DIR"
        if [[ -n "$CASSANDRA_NAR_FILE" ]]; then
            echo "$0" --local "$DISTFILE" "$CASSANDRA_NAR_FILE"
        else
            echo "$0" --local "$DISTFILE"
        fi
    fi
    echo "Delete working directory manually to clean up:"
    echo "rm -rf $WORKING_DIR"
    if [[ $COMPLETED -eq 0 && "$VERIFY_CASSANDRA_CONNECTOR" == "true" ]]; then
        NAR_DIR="${TMPDIR:-"/tmp"}/pulsar-nar"
        if [[ -d "$NAR_DIR" ]]; then
            echo "Sometimes extracted Pulsar nar files get corrupted. If you get an error 'Cannot resolve type description for org.apache.pulsar.io.cassandra.CassandraStringSink', you can try to remove the nar extraction directory with this command:"
            echo "rm -rf $(readlink -f "$NAR_DIR")"
        fi
    fi
}

sed -i.bak 's!statusFilePath=.*$!statusFilePath='"$PWD"'/status!' conf/standalone.conf && rm conf/standalone.conf.bak
touch status
PULSAR_HOST=localhost
if [[ -z "$PULSAR_IMAGE" ]]; then
    PULSAR_STANDALONE_USE_ZOOKEEPER=1 bin/pulsar standalone &> standalone.log &
    PULSAR_PID=$!
    echo $PULSAR_PID > pulsar.pid
else
    if [[ -n "$DOCKER_NETWORK" ]]; then
        docker run --name pulsar --network ${DOCKER_NETWORK} --rm -e PULSAR_STANDALONE_USE_ZOOKEEPER=1 ${PULSAR_IMAGE} bin/pulsar standalone &> standalone.log &
        PULSAR_PID=$!
        echo $PULSAR_PID > pulsar.pid
        PULSAR_HOST=pulsar
        # Update the client.conf to use the pulsar host
        sed -i 's!localhost!pulsar!' conf/client.conf
    else
        docker run --name pulsar$$ --rm -e PULSAR_STANDALONE_USE_ZOOKEEPER=1 -p 6650:6650 -p 8080:8080 ${PULSAR_IMAGE} bin/pulsar standalone &> standalone.log &
        PULSAR_PID=$!
        echo $PULSAR_PID > pulsar.pid
    fi
fi
trap kill_processes EXIT

STANDALONE_STARTUP_TIMEOUT=${PULSAR_STANDALONE_STARTUP_TIMEOUT_SECONDS:-600}
STANDALONE_WAIT_SECONDS=0
while ! grep -qi "messaging service is ready" standalone.log; do
    if [[ -n "$PULSAR_PID" ]] && ! kill -0 "$PULSAR_PID" 2>/dev/null; then
        echo "Pulsar standalone exited before becoming ready. Last lines of standalone.log:" >&2
        tail -n 100 standalone.log >&2 || true
        exit 1
    fi
    if (( STANDALONE_WAIT_SECONDS >= STANDALONE_STARTUP_TIMEOUT )); then
        echo "Timed out waiting for Pulsar standalone to start after ${STANDALONE_STARTUP_TIMEOUT} seconds. Last lines of standalone.log:" >&2
        tail -n 100 standalone.log >&2 || true
        exit 1
    fi
    echo "Waiting for Pulsar standalone to start"
    sleep 3
    STANDALONE_WAIT_SECONDS=$((STANDALONE_WAIT_SECONDS + 3))
done

curl http://${PULSAR_HOST}:8080/status.html

if [[ "$VERIFY_CASSANDRA_CONNECTOR" == "true" ]]; then
    grep "Found connector ConnectorDefinition(name=cassandra" standalone.log
fi

nc -vz4 ${PULSAR_HOST} 6650

echo "check function cluster"
curl -s http://${PULSAR_HOST}:8080/admin/v2/worker/cluster
echo ""
sleep 5

echo "check brokers"
curl -s http://${PULSAR_HOST}:8080/admin/v2/namespaces/public
echo ""
sleep 5

echo "check connectors"
curl -s http://${PULSAR_HOST}:8080/admin/v2/functions/connectors
echo ""
sleep 5


bin/pulsar-admin tenants create test
sleep 2
bin/pulsar-admin namespaces create test/test-namespace
sleep 2
bin/pulsar-admin functions create --function-config-file $PWD/examples/example-function-config.yaml --jar $PWD/examples/api-examples.jar

echo "Wait 10 seconds"
sleep 10

bin/pulsar-admin functions get --tenant test --namespace test-namespace --name example

sleep 5

bin/pulsar-admin functions status --tenant test --namespace test-namespace --name example

sleep 5

bin/pulsar-client consume -s test-sub -n 0 test_result &> consume.log &
PULSAR_CONSUMER_PID=$!

sleep 5

bin/pulsar-client produce -m "test-messages-`date`" -n 10 test_src

sleep 5

cat consume.log
if [[ "$(grep "got message" consume.log | wc -l)" -ne 10 ]]; then
    echo "Failed to consume messages"
    exit 1
fi
sleep 5

if [[ "$VERIFY_CASSANDRA_CONNECTOR" == "true" ]]; then
    CASSANDRA_HOST=localhost
    if [[ -z "$DOCKER_NETWORK" ]]; then
        docker run -d --rm --name=cassandra$$ -p 9042:9042 cassandra:3.11
    else
        docker run -d --rm --name=cassandra$$ --network ${DOCKER_NETWORK} cassandra:3.11
        CASSANDRA_HOST=cassandra$$
    fi
    echo "Wait 20 seconds"
    sleep 20
    docker exec cassandra$$ nodetool status
    docker exec -i cassandra$$ cqlsh localhost <<EOF
CREATE KEYSPACE pulsar_test_keyspace WITH replication = {'class':'SimpleStrategy', 'replication_factor':1};
USE pulsar_test_keyspace;
CREATE TABLE pulsar_test_table (key text PRIMARY KEY, col text);
EOF

    cat > examples/cassandra-sink.yml <<EOF
configs:
    roots: "${CASSANDRA_HOST}:9042"
    keyspace: "pulsar_test_keyspace"
    columnFamily: "pulsar_test_table"
    keyname: "key"
    columnName: "col"
EOF

    bin/pulsar-admin sink create --tenant public --namespace default --name cassandra-test-sink --sink-type cassandra --sink-config-file $PWD/examples/cassandra-sink.yml --inputs test_cassandra
    sleep 5
    bin/pulsar-admin sink get --tenant public --namespace default --name cassandra-test-sink
    sleep 5
    bin/pulsar-admin sink status --tenant public --namespace default --name cassandra-test-sink

    for i in {0..10}; do bin/pulsar-client produce -m "key-$i" -n 1 test_cassandra; done
    sleep 5

    bin/pulsar-admin sink status --tenant public --namespace default --name cassandra-test-sink

    docker exec -i cassandra$$ cqlsh localhost > test_table.log <<EOF
use pulsar_test_keyspace;
select * from pulsar_test_table;
EOF
    cat test_table.log
    if [[ "$(grep "key-" test_table.log | wc -l)" -ne 11 ]]; then
        echo "Cassandra sink failed to write to Cassandra"
        exit 1
    fi

    bin/pulsar-admin sink delete --tenant public --namespace default --name cassandra-test-sink
    sleep 5
fi

bin/pulsar-admin functions create --function-config-file $PWD/examples/example-function-config.yaml --jar $PWD/examples/api-examples.jar --name word_count --className org.apache.pulsar.functions.api.examples.WordCountFunction --inputs test_wordcount_src --output test_wordcount_dest

sleep 5

bin/pulsar-admin functions get --tenant test --namespace test-namespace --name word_count

sleep 5

bin/pulsar-admin functions status --tenant test --namespace test-namespace --name word_count

sleep 5

bin/pulsar-client produce -m "hello" -n 10 test_wordcount_src

sleep 5

bin/pulsar-admin functions querystate --tenant test --namespace test-namespace --name word_count -k hello

sleep 5

bin/pulsar-client produce -m "hello" -n 10 test_wordcount_src

sleep 5

bin/pulsar-admin functions querystate --tenant test --namespace test-namespace --name word_count -k hello > word_count.json

if [[ "$(cat word_count.json | jq  -r .numberValue)" != "20" ]]; then
    cat word_count.json || true
    echo "Word count function failed"
    exit 1
fi

bin/pulsar-admin functions delete --tenant test --namespace test-namespace --name word_count

set +xe
COMPLETED=1
echo "All validation steps completed! (there are manual validation steps that are not automated)"

if [[ -n "$PULSAR_SRC_DIR" && -f "$PULSAR_SRC_DIR/gradlew" ]]; then
    (cd "$PULSAR_SRC_DIR" && bash ./gradlew --version)
elif command -v mvn &> /dev/null; then
    mvn --version
else
    java -version
fi

if [[ ! $LOCAL ]]; then
cat <<EOF
Vote for pulsar-$VERSION-candidate-$CANDIDATE with this email body:
====================

+1 (binding/non-binding)

$(
if [[ ! $SKIP_BUILD ]]; then
    echo "- Built from source"
fi
)
- Checked the signatures of the source and binary release artifacts
- Ran pulsar standalone
  - Checked producer and consumer
$(
if [[ "$VERIFY_CASSANDRA_CONNECTOR" == "true" ]]; then
    echo "  - Verified the Cassandra connector"
fi
)
  - Verified the Stateful function

====================
EOF
fi
