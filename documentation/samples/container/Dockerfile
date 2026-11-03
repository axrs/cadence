# The container of the notes server.
#
# Build it from the root of the repository. The samples resolve from the pub workspace of the root:
#
#   docker build -f documentation/samples/container/Dockerfile -t notes .
#
# Stage 1: compile the server and its native libraries.
# The tag and the digest pin the image of the build, so that each build uses the same SDK. Change both together.
FROM dart:3.14.2@sha256:5785392039a40391f13e9c437676e9801b2457e9345d62d262e00b4ac6c4b591 AS build
WORKDIR /src
COPY . .
# The lock file gives the versions of the packages. The build stops if a package does not agree with it.
RUN dart pub get --enforce-lockfile
# The samples use a package with native code (`sqlite3`), so `dart build cli` makes a bundle: the program in `bin`
# and its native libraries in `lib`.
WORKDIR /src/documentation/samples
RUN dart build cli --target bin/notes_server.dart --output /out

# Stage 2: an empty image with the program and the runtime files of the `dart` image only.
# The image has no shell, no package manager and no other program.
FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /out/bundle/ /app/
ENV PORT=8080
EXPOSE 8080
# The user and the group `nobody`. The user cannot change the files of the image, because `root` owns them.
USER 65534:65534
ENTRYPOINT ["/app/bin/notes_server"]
