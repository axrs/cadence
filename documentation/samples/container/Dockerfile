# The container of the notes server.
#
# Build it from the root of the repository. The samples resolve from the pub workspace of the root:
#
#   docker build -f documentation/samples/container/Dockerfile -t notes .
#
# Stage 1: compile the server to one native program.
FROM dart:stable AS build
WORKDIR /src
COPY . .
RUN dart pub get
RUN dart compile exe documentation/samples/bin/notes_server.dart -o /server

# Stage 2: an empty image with the program and the runtime files of the `dart` image only.
FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /server /server
ENV PORT=8080
EXPOSE 8080
USER 65534
ENTRYPOINT ["/server"]
