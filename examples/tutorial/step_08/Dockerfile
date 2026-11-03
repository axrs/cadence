# The container of the shop service.
#
# Build it from the root of the repository. The tutorial packages resolve from the pub workspace of the root:
#
#   docker build -f examples/tutorial/step_08/Dockerfile -t tutorial-shop .
#
# Stage 1: compile the server to one native program.
# The tag and the digest pin the image of the build, so that each build uses the same SDK. Change both together.
FROM dart:3.14.2@sha256:5785392039a40391f13e9c437676e9801b2457e9345d62d262e00b4ac6c4b591 AS build
WORKDIR /src
COPY . .
# The lock file gives the versions of the packages. The build stops if a package does not agree with it.
RUN dart pub get --enforce-lockfile
RUN dart compile exe examples/tutorial/step_08/bin/server.dart -o /server

# Stage 2: an empty image with the program and the runtime files of the `dart` image only.
# The image has no shell, no package manager and no other program. The runtime files are the C library, the
# dynamic loader and the certificates of the certificate authorities, for TLS.
FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /server /server

# The server reads these variables. Give `CURSOR_KEY` and `DATABASE_URL` when you start the container.
# The server listens on all the addresses of the container, because a client outside the container must connect.
ENV HOST=0.0.0.0
ENV PORT=8080
EXPOSE 8080
# The user and the group `nobody`. The user cannot change the files of the image, because `root` owns them.
USER 65534:65534
ENTRYPOINT ["/server"]
