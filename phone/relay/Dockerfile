# Stage 1: compile a self-contained native executable.
FROM dart:stable AS build

WORKDIR /app

COPY pubspec.* ./
RUN dart pub get

COPY bin/ bin/
COPY lib/ lib/
RUN dart compile exe bin/relay.dart -o /app/relay

# Stage 2: minimal runtime image running as a non-root user.
FROM scratch

COPY --from=build /runtime/ /
COPY --from=build /app/relay /app/relay

USER 65532:65532

EXPOSE 8787

ENTRYPOINT ["/app/relay"]
