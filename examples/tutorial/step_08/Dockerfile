# The container of the shop service.
#
# Build it from the root of the repository. The tutorial packages resolve from the pub workspace of the root:
#
#   docker build -f examples/tutorial/step_08/Dockerfile -t tutorial-shop .
#
# Stage 1: compile the server to one native program.
FROM dart:stable AS build
WORKDIR /src
COPY . .
RUN dart pub get
RUN dart compile exe examples/tutorial/step_08/bin/server.dart -o /server

# Stage 2: an empty image with the program and the runtime files of the `dart` image only.
FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /server /server

# The server reads these variables. Give `CURSOR_KEY` and `DATABASE_URL` when you start the container.
# The server listens on all the addresses of the container, because a client outside the container must connect.
ENV HOST=0.0.0.0
ENV PORT=8080
EXPOSE 8080
USER 65534
ENTRYPOINT ["/server"]
