FROM node:24-alpine
WORKDIR /srv
COPY --chown=node:node server.mjs .
USER node
ENV PORT=8080
CMD ["node","server.mjs"]
