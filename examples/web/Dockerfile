FROM busybox AS assets
WORKDIR /source
COPY index.html .
RUN test -s index.html && mkdir /publish && cp index.html /publish/

FROM busybox
WORKDIR /srv
COPY --from=assets /publish/ .
USER 1001
CMD ["/bin/httpd", "-f", "-p", "8080"]
