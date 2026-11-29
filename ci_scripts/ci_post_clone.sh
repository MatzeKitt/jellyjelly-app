#!/bin/zsh
# Prepares the iOS build on Xcode Cloud, which runs this right after cloning.
#
# The Xcode project isn't in the repository, since XcodeGen generates it from
# project.yml, so this sets the version and generates the project. Only its
# Package.resolved is committed, as Xcode Cloud doesn't resolve packages itself.
#
# A tag like v1.2.3 becomes the version (CFBundleShortVersionString), like for
# the Mac release. The build number (CFBundleVersion) is Xcode Cloud's, as App
# Store Connect needs a new one for every upload. The tag message becomes the
# notes for TestFlight testers.

set -euo pipefail

if [[ "${CI:-}" != "TRUE" ]]; then
	echo "This script runs on Xcode Cloud only, as it changes project.yml." >&2
	exit 1
fi

cd "$CI_PRIMARY_REPOSITORY_PATH"

if [[ -n "${CI_TAG:-}" ]]; then
	version="${CI_TAG#v}"
	pattern='^[0-9]+\.[0-9]+\.[0-9]+$'
	if [[ ! "$version" =~ $pattern ]]; then
		echo "error: Tag $CI_TAG isn't a version like v1.2.3." >&2
		exit 1
	fi
	sed -i '' -E "s/^( +MARKETING_VERSION: ).*/\1\"$version\"/" project.yml

	# Annotated tags carry the release notes; a clone may not have the tag object yet. The braces
	# matter: zsh reads `$CI_TAG:r` as its `:r` modifier, which strips the ".0" of "v1.0.0".
	git fetch --quiet --force origin "refs/tags/${CI_TAG}:refs/tags/${CI_TAG}" || true
	notes="$(git for-each-ref "refs/tags/$CI_TAG" --format='%(contents)')"
	if [[ -n "$notes" ]]; then
		mkdir -p TestFlight
		# TestFlight takes at most 4000 characters.
		print -r -- "${notes[1,4000]}" > TestFlight/WhatToTest.en-US.txt
	fi
fi

sed -i '' -E "s/^( +CURRENT_PROJECT_VERSION: ).*/\1\"$CI_BUILD_NUMBER\"/" project.yml
grep -E "^ +(MARKETING_VERSION|CURRENT_PROJECT_VERSION):" project.yml

brew install xcodegen
# Keeps the committed Package.resolved, which Xcode Cloud resolves the packages from.
xcodegen generate
