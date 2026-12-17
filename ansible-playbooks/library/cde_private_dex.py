#!/usr/bin/python

DOCUMENTATION = r"""
---
module: cde_private_dex
short_description: Invoke private CDE DEX Virtual Cluster operations
description:
  - Authenticates to the CDP Private Cloud console with a short-lived session.
  - Selects the same runtime catalog used by the private CDE console.
  - Creates a Virtual Cluster through the private DEX instance API.
options:
  base_url:
    description: CDP Private Cloud console base URL.
    required: true
    type: str
  account_id:
    description: Optional CDP account identifier for local console authentication.
    type: str
  username:
    description: Local console login username.
    required: true
    type: str
  password:
    description: Local console login password.
    required: true
    type: str
  cluster_id:
    description: Private CDE service cluster identifier.
    required: true
    type: str
  name:
    description: Virtual Cluster name.
    required: true
    type: str
  datalake_version:
    description: Deployed CDP Runtime version used for catalog compatibility.
    required: true
    type: str
  spark_version:
    description: Required Spark runtime version.
    required: true
    type: str
  runtime_catalog_id:
    description: Optional explicit runtime catalog identifier.
    type: str
  allow_next_patch_catalog:
    description:
      - Allow the newest catalog from the same Runtime major/minor when its
        declared maximum is exactly one patch behind the deployed Runtime.
    type: bool
    default: false
  payload:
    description: UI-compatible Virtual Cluster configuration.
    required: true
    type: dict
  validate_certs:
    description: Validate the console TLS certificate.
    type: bool
    default: true
  ca_path:
    description: Optional CA bundle used for console TLS validation.
    type: path
  timeout:
    description: HTTP request timeout in seconds.
    type: int
    default: 60
author:
  - CDP on-prem automation contributors
"""

RETURN = r"""
status:
  description: HTTP status returned by the DEX operation.
  type: int
  returned: always
runtime_catalog:
  description: Non-sensitive metadata for the selected runtime catalog.
  type: dict
  returned: always
catalog_fallback:
  description: Whether the one-patch Runtime catalog fallback was used.
  type: bool
  returned: always
response:
  description: Parsed non-sensitive DEX response.
  type: dict
  returned: when available
"""

import json
import re
import ssl
from http.cookiejar import Cookie, CookieJar
from http.cookies import CookieError, SimpleCookie
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, quote, urlencode, urljoin, urlparse
from urllib.request import (
    HTTPRedirectHandler,
    HTTPCookieProcessor,
    HTTPSHandler,
    Request,
    build_opener,
)

from ansible.module_utils.basic import AnsibleModule


class NoRedirectHandler(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def build_ssl_context(validate_certs, ca_path):
    if not validate_certs:
        return ssl._create_unverified_context()
    if ca_path:
        return ssl.create_default_context(cafile=ca_path)
    return ssl.create_default_context()


def request(opener, request_value, timeout):
    try:
        with opener.open(request_value, timeout=timeout) as response:
            return response.getcode(), response.headers, response.read()
    except HTTPError as error:
        return error.code, error.headers, error.read()
    except (OSError, URLError) as error:
        raise RuntimeError(str(error)) from error


def parse_json(body):
    if not body:
        return {}
    try:
        return json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return {"message": body.decode("utf-8", errors="replace")}


def parse_version(value):
    numbers = re.findall(r"\d+", str(value))
    return tuple(int(number) for number in numbers[:3])


def catalog_metadata(catalog):
    attributes = catalog.get("attr", {})
    return {
        "id": catalog.get("id", ""),
        "cde_version": attributes.get("cdeVersion", ""),
        "datalake_version": attributes.get("datalakeVersion", ""),
        "datalake_min_version": attributes.get("dlMinVersion", ""),
        "datalake_max_version": attributes.get("dlMaxVersion", ""),
        "spark_version": attributes.get("sparkVersion", ""),
        "os_name": attributes.get("osName", ""),
        "runtime_arch": attributes.get("runtimeArch", []),
    }


def select_runtime_catalog(
    catalogs,
    cde_version,
    datalake_version,
    spark_version,
    architecture,
    runtime_catalog_id="",
    allow_next_patch_catalog=False,
):
    normalized_cde_version = re.sub(r"-b\d+$", "", cde_version)
    candidates = []
    for catalog in catalogs:
        attributes = catalog.get("attr", {})
        if (
            attributes.get("cdeVersion") == normalized_cde_version
            and attributes.get("sparkVersion") == spark_version
            and attributes.get("platformPVC") is True
            and architecture in attributes.get("runtimeArch", [])
            and "redhat" not in attributes.get("osName", "").lower()
        ):
            candidates.append(catalog)

    if runtime_catalog_id:
        selected = next(
            (
                catalog
                for catalog in candidates
                if catalog.get("id") == runtime_catalog_id
            ),
            None,
        )
        if selected is None:
            raise ValueError(
                "The configured runtime catalog is not applicable to the "
                "selected CDE, Spark, platform, and architecture."
            )
        return selected, False

    requested = parse_version(datalake_version)
    compatible = [
        catalog
        for catalog in candidates
        if (
            parse_version(catalog.get("attr", {}).get("dlMinVersion", ""))
            <= requested
            <= parse_version(catalog.get("attr", {}).get("dlMaxVersion", ""))
        )
    ]
    if compatible:
        return max(
            compatible,
            key=lambda catalog: (
                parse_version(
                    catalog.get("attr", {}).get("datalakeVersion", "")
                ),
                bool(catalog.get("defaultRuntime", False)),
            ),
        ), False

    if allow_next_patch_catalog and len(requested) == 3:
        fallback = [
            catalog
            for catalog in candidates
            if (
                parse_version(
                    catalog.get("attr", {}).get("dlMaxVersion", "")
                )[:2]
                == requested[:2]
                and len(
                    parse_version(
                        catalog.get("attr", {}).get("dlMaxVersion", "")
                    )
                )
                == 3
                and parse_version(
                    catalog.get("attr", {}).get("dlMaxVersion", "")
                )[2]
                == requested[2] - 1
            )
        ]
        if fallback:
            return max(
                fallback,
                key=lambda catalog: parse_version(
                    catalog.get("attr", {}).get("datalakeVersion", "")
                ),
            ), True

    raise ValueError(
        "No applicable private runtime catalog was found for "
        f"CDE {normalized_cde_version}, Runtime {datalake_version}, "
        f"Spark {spark_version}, and architecture {architecture}."
    )


def ensure_session_cookie(cookie_jar, headers, base_url):
    if any(
        cookie.name == "cdp-pvt-session-token"
        for cookie in cookie_jar
    ):
        return True
    set_cookie_headers = (
        headers.get_all("Set-Cookie", [])
        + headers.get_all("Set-Cookie2", [])
    )
    for header in set_cookie_headers:
        parsed = SimpleCookie()
        try:
            parsed.load(header)
        except CookieError:
            pass
        token = (
            parsed["cdp-pvt-session-token"].value
            if "cdp-pvt-session-token" in parsed
            else ""
        )
        if not token:
            match = re.search(
                r"(?:^|,\s*)\s*cdp-pvt-session-token=([^;,\r\n]+)",
                header,
                flags=re.IGNORECASE,
            )
            token = match.group(1).strip().strip('"') if match else ""
        if token:
            parsed_url = urlparse(base_url)
            cookie_jar.set_cookie(
                Cookie(
                    version=0,
                    name="cdp-pvt-session-token",
                    value=token,
                    port=None,
                    port_specified=False,
                    domain=parsed_url.hostname,
                    domain_specified=False,
                    domain_initial_dot=False,
                    path="/",
                    path_specified=True,
                    secure=parsed_url.scheme == "https",
                    expires=None,
                    discard=True,
                    comment=None,
                    comment_url=None,
                    rest={},
                )
            )
            return True
    return False


def authenticate(
    opener,
    cookie_jar,
    base_url,
    account_id,
    username,
    password,
    timeout,
):
    login_redirect = f"{base_url}/commonconsole"
    bootstrap_url = (
        f"{base_url}/authenticate/login?"
        f"loginRedirect={quote(login_redirect, safe='')}"
    )
    status, headers, body = request(
        opener,
        Request(
            bootstrap_url,
            headers={"Accept": "text/html,application/xhtml+xml"},
            method="GET",
        ),
        timeout,
    )
    if status not in (200, 302, 303):
        raise ValueError(
            f"Private console login bootstrap returned HTTP {status}: "
            f"{parse_json(body)}"
        )
    challenge_location = headers.get("Location", "")
    challenge_query = parse_qs(urlparse(challenge_location).query)
    discovered_account_id = (
        challenge_query.get("accountId", [account_id])[0]
        or account_id
    )
    challenge_referer = (
        urljoin(base_url + "/", challenge_location)
        if challenge_location
        else f"{base_url}/authenticate-ui/challenge.html"
    )
    login_url = (
        f"{base_url}/authenticate/callback/local?"
        f"accountId={quote(discovered_account_id, safe='')}&"
        f"loginRedirect={quote(login_redirect, safe='')}"
    )
    login_status, login_headers, login_body = request(
        opener,
        Request(
            login_url,
            data=urlencode(
                {"username": username, "password": password}
            ).encode("utf-8"),
            headers={
                "Accept": "text/html,application/xhtml+xml",
                "Content-Type": "application/x-www-form-urlencoded",
                "Origin": base_url,
                "Referer": challenge_referer,
            },
            method="POST",
        ),
        timeout,
    )
    if not ensure_session_cookie(
        cookie_jar,
        login_headers,
        base_url,
    ):
        raise ValueError(
            "Private console local login did not return a session cookie "
            f"for user {username}; HTTP={login_status}; "
            f"response={parse_json(login_body)}"
        )


def main():
    module = AnsibleModule(
        argument_spec={
            "base_url": {"type": "str", "required": True},
            "account_id": {"type": "str", "default": ""},
            "username": {"type": "str", "required": True},
            "password": {"type": "str", "required": True, "no_log": True},
            "cluster_id": {"type": "str", "required": True},
            "name": {"type": "str", "required": True},
            "datalake_version": {"type": "str", "required": True},
            "spark_version": {"type": "str", "required": True},
            "runtime_catalog_id": {"type": "str", "default": ""},
            "allow_next_patch_catalog": {"type": "bool", "default": False},
            "payload": {"type": "dict", "required": True},
            "validate_certs": {"type": "bool", "default": True},
            "ca_path": {"type": "path", "required": False},
            "timeout": {"type": "int", "default": 60},
        },
        supports_check_mode=True,
    )
    base_url = module.params["base_url"].rstrip("/")
    timeout = module.params["timeout"]
    try:
        context = build_ssl_context(
            module.params["validate_certs"],
            module.params["ca_path"],
        )
    except OSError as error:
        module.fail_json(msg=f"Unable to initialize console TLS: {error}")
    cookie_jar = CookieJar()
    opener = build_opener(
        NoRedirectHandler(),
        HTTPSHandler(context=context),
        HTTPCookieProcessor(cookie_jar),
    )
    try:
        authenticate(
            opener,
            cookie_jar,
            base_url,
            module.params["account_id"],
            module.params["username"],
            module.params["password"],
            timeout,
        )
        cluster_url = (
            f"{base_url}/dex/api/v1/cluster/"
            f"{quote(module.params['cluster_id'], safe='')}"
        )
        cluster_status, _, cluster_body = request(
            opener,
            Request(
                cluster_url,
                headers={"Accept": "application/json"},
                method="GET",
            ),
            timeout,
        )
        if cluster_status != 200:
            module.fail_json(
                msg=f"Private CDE service lookup returned HTTP {cluster_status}.",
                status=cluster_status,
                response=parse_json(cluster_body),
            )
        cluster = parse_json(cluster_body)
        cluster_info = cluster.get("clusterInfo", {})
        architecture = (
            "arm64"
            if cluster_info.get("ARM64Enabled") is True
            else "amd64"
        )
        catalog_status, _, catalog_body = request(
            opener,
            Request(
                f"{base_url}/dex/api/v1/runtime-catalog",
                headers={"Accept": "application/json"},
                method="GET",
            ),
            timeout,
        )
        if catalog_status != 200:
            module.fail_json(
                msg=(
                    "Private CDE runtime catalog lookup returned "
                    f"HTTP {catalog_status}."
                ),
                status=catalog_status,
                response=parse_json(catalog_body),
            )
        catalogs = parse_json(catalog_body)
        if not isinstance(catalogs, list):
            module.fail_json(
                msg="Private CDE runtime catalog response was not a list.",
                status=catalog_status,
                response=catalogs,
            )
        selected, used_fallback = select_runtime_catalog(
            catalogs,
            cluster_info.get("Version", ""),
            module.params["datalake_version"],
            module.params["spark_version"],
            architecture,
            module.params["runtime_catalog_id"],
            module.params["allow_next_patch_catalog"],
        )
    except (RuntimeError, ValueError) as error:
        module.fail_json(msg=str(error))

    response_metadata = catalog_metadata(selected)
    if module.check_mode:
        module.exit_json(
            changed=True,
            status=0,
            runtime_catalog=response_metadata,
            catalog_fallback=used_fallback,
            response={},
        )
    payload = dict(module.params["payload"])
    payload["name"] = module.params["name"]
    payload["runtimeCatalogID"] = selected["id"]
    create_url = (
        f"{base_url}/dex/api/v1/cluster/"
        f"{quote(module.params['cluster_id'], safe='')}/instance"
    )
    try:
        status, _, response_body = request(
            opener,
            Request(
                create_url,
                data=json.dumps(payload, separators=(",", ":")).encode("utf-8"),
                headers={
                    "Accept": "application/json, text/plain, */*",
                    "Content-Type": "application/json",
                    "Origin": base_url,
                    "Referer": (
                        f"{base_url}/dex/administration/create-instance/"
                        f"{quote(module.params['cluster_id'], safe='')}"
                    ),
                },
                method="POST",
            ),
            timeout,
        )
    except RuntimeError as error:
        module.fail_json(msg=f"Private DEX request failed: {error}")
    response = parse_json(response_body)
    if status not in (200, 201, 202):
        module.fail_json(
            msg=f"Private DEX Virtual Cluster creation returned HTTP {status}.",
            status=status,
            response=response,
            runtime_catalog=response_metadata,
            catalog_fallback=used_fallback,
        )
    module.exit_json(
        changed=True,
        status=status,
        response=response,
        runtime_catalog=response_metadata,
        catalog_fallback=used_fallback,
    )


if __name__ == "__main__":
    main()
