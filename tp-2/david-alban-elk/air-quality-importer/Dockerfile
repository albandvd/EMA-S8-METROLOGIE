FROM docker.elastic.co/logstash/logstash:8.19.16

USER root
RUN mkdir -p /data
COPY Air_Quality.log /data/Air_Quality.log
COPY pipeline.conf /usr/share/logstash/pipeline/logstash.conf

USER logstash
