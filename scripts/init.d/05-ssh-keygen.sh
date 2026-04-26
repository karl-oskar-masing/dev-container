#!/bin/bash
# Generate SSH host keys at container startup — never baked into the image.
# Each container instance gets unique host keys.
ssh-keygen -A
