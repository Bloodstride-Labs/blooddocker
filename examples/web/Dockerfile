FROM busybox
WORKDIR /srv
COPY index.html .
RUN test -s index.html
USER 1001
CMD ["/bin/httpd", "-f", "-p", "8080"]
