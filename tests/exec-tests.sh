#!/usr/bin/env bash
# shellcheck disable=SC1091

set -e
set -u

ROOT_DIR=$(git rev-parse --show-toplevel)
. "$ROOT_DIR/tests/general.sh"

IMAGE_TYPE="$1"
shift

if echo "$IMAGE_TYPE" | grep -q "\-user"; then
    OS_USER="test"
else
    OS_USER="root"
fi

# shellcheck disable=SC2317
function clean_up() {
    run_docker rmi "githooks:$IMAGE_TYPE" &>/dev/null || true
    run_docker rmi "githooks:$IMAGE_TYPE-base" &>/dev/null || true
    run_docker volume rm gh-test-tmp &>/dev/null || true
}

trap clean_up EXIT

function build_image() {
    local docker_group_id="$1"

    # Build container to only copy to volumes.
    cat <<EOF | run_docker build \
        --force-rm -t "githooks:volumecopy" -f - . || exit 1
    FROM scratch
    CMD you-should-not-run-this-container
EOF

    # Build the Githooks test container.
    cat <<EOF | run_docker build \
        --build-arg "DOCKER_GROUP_ID=$docker_group_id" \
        --force-rm -t "githooks:$IMAGE_TYPE" -f - "$ROOT_DIR" || exit 1

FROM githooks:$IMAGE_TYPE-base
ARG DOCKER_GROUP_ID

ENV DOCKER_RUNNING=true
ENV GH_SCRIPTS="/var/lib/githooks-scripts"
ENV GH_TESTS="/var/lib/githooks-tests"
ENV GH_TEST_TMP="/tmp/githooks"
ENV GH_TEST_REPO="/var/lib/githooks"
ENV GH_TEST_BIN="/var/lib/githooks/githooks/bin"
ENV GH_TEST_GIT_CORE="/usr/share/git-core"

${ADDITIONAL_PRE_INSTALL_STEPS:-}

# Add sources
COPY --chown=$OS_USER:$OS_USER githooks "\$GH_TEST_REPO/githooks"
RUN mkdir -p "\$GH_TEST_REPO/.githooks"
COPY --chown=$OS_USER:$OS_USER .githooks/README.md "\$GH_TEST_REPO/.githooks/README.md"
COPY --chown=$OS_USER:$OS_USER examples "\$GH_TEST_REPO/examples"

# Setup Githooks
ADD tests/setup-githooks.sh "\$GH_TESTS/"
RUN bash "\$GH_TESTS/setup-githooks.sh"

# Add all tests
ADD tests "\$GH_TESTS"
ADD scripts "\$GH_SCRIPTS"

# Git-Core folder must be existing.
RUN [ -d "\$GH_TEST_GIT_CORE/templates/hooks" ]

${ADDITIONAL_INSTALL_STEPS:-}

RUN echo "Git version: \$(git --version)"
WORKDIR \$GH_TESTS
EOF

}

# Only works on linux (macOS does not need it)
dockerGroupId=$(getent group run_docker 2>/dev/null | cut -d: -f3) || true
echo "run_docker group id: $dockerGroupId"
build_image "$dockerGroupId"

# Create a volume where all test setup and repositories go in.
# Is mounted to `/tmp`.
delete_container_volume gh-test-tmp &>/dev/null || true
run_docker volume create gh-test-tmp

# Privileged --privileged is needed if you want
# launch nested containers when not sharing the run_docker socket.
# Both are dangerous and should be handled with care.
run_docker run \
    --privileged \
    --rm \
    -a stdout -a stderr \
    -v "gh-test-tmp:/tmp" \
    -v "/var/run/docker.sock:/var/run/docker.sock" \
    "githooks:$IMAGE_TYPE" \
    bash ./exec-steps.sh "$@"
