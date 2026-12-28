# The potluck command, for a maintainer's work beside the hub: see compose.yml. People who share a computer install it with uv.
FROM python:3.13-slim
# Without support for graphics cards, which saves gigabytes. With it: --build-arg TORCH=https://pypi.org/simple
ARG TORCH=https://download.pytorch.org/whl/cpu
RUN pip install --no-cache-dir torch --index-url $TORCH
WORKDIR /app
COPY pyproject.toml ./
COPY potluck ./potluck
RUN pip install --no-cache-dir . \
 && useradd --create-home --uid 10001 app && mkdir /home/app/.potluck && chown app /home/app/.potluck
USER app
VOLUME /home/app/.potluck
WORKDIR /home/app/.potluck
ENTRYPOINT ["potluck"]
