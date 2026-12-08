import os, sys

# Works from the repository root or from the SwiftPOS folder.
root = None
for candidate in (".", ".."):
    if os.path.exists(os.path.join(candidate, ".github", "workflows", "ci.yml")):
        root = candidate
        break
if root is None:
    sys.exit("STOP - could not find .github/workflows/ci.yml (run this from /workspaces/swift or /workspaces/swift/SwiftPOS)")
ci_path = os.path.join(root, ".github", "workflows", "ci.yml")
docker_path = os.path.join(root, "SwiftPOS", "Dockerfile")
if not os.path.exists(docker_path):
    sys.exit("STOP - could not find " + docker_path)

ci = open(ci_path, encoding="utf-8").read()
dockerfile = open(docker_path, encoding="utf-8").read()
if "docker-image:" in ci:
    sys.exit("This patch is already applied. Nothing to do.")
for needle in ("container: swift:6.0.2", "run: swift build", "run: swift test"):
    if needle not in ci:
        sys.exit("STOP - ci.yml is not in the shape I expected (missing: " + needle + "). Nothing was changed; paste ci.yml here.")
if dockerfile.count("FROM swift:6.0-noble AS build") != 1:
    sys.exit("STOP - could not find 'FROM swift:6.0-noble AS build' in the Dockerfile. Nothing was changed.")

new_ci = '''name: CI

# Builds the app, runs the unit tests, and checks that the release build and the Docker image still build.
# This only reports problems; it does not deploy anything.
on:
  push:
    branches: [main]
  pull_request:

permissions:
  contents: read

# A newer push cancels the run that is still going for the same branch.
concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true

jobs:
  build-and-test:
    runs-on: ubuntu-latest
    timeout-minutes: 30
    # Same Swift version and Ubuntu release as the Dockerfile.
    container: swift:6.0.2-noble
    defaults:
      run:
        working-directory: SwiftPOS
    steps:
      - uses: actions/checkout@v4

      - name: Cache Swift build
        uses: actions/cache@v4
        with:
          path: SwiftPOS/.build
          key: swift-6.0.2-noble-${{ hashFiles('SwiftPOS/Package.resolved') }}
          restore-keys: swift-6.0.2-noble-

      - name: Build (debug)
        run: swift build

      - name: Test
        run: swift test

      # Render builds the app in release mode with a static standard library, so check that here too.
      - name: Build (release, same flags as the Dockerfile)
        run: swift build -c release --static-swift-stdlib

  docker-image:
    runs-on: ubuntu-latest
    timeout-minutes: 30
    needs: build-and-test
    steps:
      - uses: actions/checkout@v4

      - name: Build the Docker image (nothing is pushed)
        run: docker build --tag swiftpos-ci SwiftPOS
'''
open(ci_path, "w", encoding="utf-8").write(new_ci)
open(docker_path, "w", encoding="utf-8").write(dockerfile.replace("FROM swift:6.0-noble AS build", "FROM swift:6.0.2-noble AS build"))
print("CI now also builds the release binary and the Docker image; CI and Docker use the same Swift version.")
