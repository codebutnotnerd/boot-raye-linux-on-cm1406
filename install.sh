#!/bin/bash
exec bash "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/install/install-usb.sh" "$@"
