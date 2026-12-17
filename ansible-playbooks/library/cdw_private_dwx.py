#!/usr/bin/python

DOCUMENTATION = r"""
---
module: cdw_private_dwx
short_description: Invoke private CDW DWX operations
description:
  - Authenticates to the CDP Private Cloud console with a short-lived session.
  - Invokes private DWX REST operations without persisting browser cookies.
options:
  base_url:
    description: CDP Private Cloud console base URL.
    required: true
    type: str
  account_id:
    description: CDP account identifier used by local console authentication.
    required: true
    type: str
  username:
    description: Local console login username.
    required: true
    type: str
  password:
    description: Local console login password.
    required: true
    type: str
  operation:
    description: Private DWX operation to perform.
    required: true
    choices:
      - activate_environment
      - create_hive_virtual_warehouse
    type: str
  environment:
    description: CDP environment name.
    required: true
    type: str
  cluster_id:
    description: CDW cluster identifier required for Virtual Warehouse creation.
    type: str
  environment_crn:
    description: Environment CRN required for activation.
    type: str
  payload:
    description: Exact JSON payload for the selected operation.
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

EXAMPLES = r"""
- name: Activate CDW Low Resource Mode
  cdw_private_dwx:
    base_url: https://console-cdp.apps.example.internal
    account_id: account-id
    username: admin
    password: "{{ console_password }}"
    operation: activate_environment
    environment: env-example
    environment_crn: crn:altus:environments:us-west-1:account-id:environment:example/id
    payload:
      clusterName: example
      validationOnly: false
      customEnvSubdomain: ""
      enableLowResourceMode: true
      envBootstrap:
        proxyInfo: {}

- name: Create reduced-resource Hive Virtual Warehouse
  cdw_private_dwx:
    base_url: https://console-cdp.apps.example.internal
    account_id: account-id
    username: admin
    password: "{{ console_password }}"
    operation: create_hive_virtual_warehouse
    environment: env-example
    cluster_id: cluster-id
    payload:
      computeName: hive-vw
      warehouseId: warehouse-example
      tShirtSize: xsmall
      resourceTemplate: hive-low
"""

RETURN = r"""
status:
  description: HTTP status returned by the DWX operation.
  type: int
  returned: always
response:
  description: Parsed non-sensitive DWX response.
  type: dict
  returned: when available
adopted:
  description: Whether an exact already-activated response was adopted.
  type: bool
  returned: always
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


def read_response(response):
    return response.getcode(), response.headers, response.read()


def request(opener, request, timeout):
    try:
        with opener.open(request, timeout=timeout) as response:
            return read_response(response)
    except HTTPError as error:
        return error.code, error.headers, error.read()
    except (OSError, URLError) as error:
        raise RuntimeError(str(error)) from error


def parse_json(body):
    if not body:
        return {}
    try:
        value = json.loads(body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return {"message": body.decode("utf-8", errors="replace")}
    return value if isinstance(value, dict) else {"value": value}


def build_login_body(username, password):
    return urlencode(
        {
            "username": username,
            "password": password,
        }
    ).encode("utf-8")


def build_operation_url(
    base_url,
    operation,
    environment_crn=None,
    cluster_id=None,
):
    if operation == "activate_environment":
        return (
            f"{base_url}/dwx/api/v2/environments?"
            f"environmentCrn={quote(environment_crn, safe='')}"
        )
    return (
        f"{base_url}/dwx/api/v2/environments/"
        f"{quote(cluster_id, safe='')}/llaps?start"
    )


def parse_login_failure(body):
    if b"challenge-bundle.js" in body and b"/authenticate-ui/" in body:
        return {
            "message": (
                "Private console returned the authentication challenge page "
                "after the local-login callback."
            )
        }
    return parse_json(body)


def parse_existing_cluster_id(status, response):
    if status != 500 or not isinstance(response, dict):
        return ""
    message = str(response.get("message", "")).strip()
    match = re.fullmatch(
        r"environment is already activated "
        r"\(existing clusterId:\s*([A-Za-z0-9._:-]+)\)",
        message,
        flags=re.IGNORECASE,
    )
    return match.group(1) if match else ""


def ensure_session_cookie(cookie_jar, headers, base_url):
    session_cookie = next(
        (cookie for cookie in cookie_jar if cookie.name == "cdp-pvt-session-token"),
        None,
    )
    if session_cookie is not None:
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
            token_match = re.search(
                r"(?:^|,\s*)\s*cdp-pvt-session-token=([^;,\r\n]+)",
                header,
                flags=re.IGNORECASE,
            )
            token = (
                token_match.group(1).strip().strip('"')
                if token_match
                else ""
            )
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


def main():
    module = AnsibleModule(
        argument_spec={
            "base_url": {"type": "str", "required": True},
            "account_id": {"type": "str", "required": True},
            "username": {"type": "str", "required": True},
            "password": {"type": "str", "required": True, "no_log": True},
            "operation": {
                "type": "str",
                "required": True,
                "choices": [
                    "activate_environment",
                    "create_hive_virtual_warehouse",
                ],
            },
            "environment": {"type": "str", "required": True},
            "cluster_id": {"type": "str", "required": False},
            "environment_crn": {"type": "str", "required": False},
            "payload": {"type": "dict", "required": True},
            "validate_certs": {"type": "bool", "default": True},
            "ca_path": {"type": "path", "required": False},
            "timeout": {"type": "int", "default": 60},
        },
        required_if=[
            ("operation", "activate_environment", ["environment_crn"]),
            ("operation", "create_hive_virtual_warehouse", ["cluster_id"]),
        ],
        supports_check_mode=True,
    )

    base_url = module.params["base_url"].rstrip("/")
    account_id = module.params["account_id"]
    environment = module.params["environment"]
    operation = module.params["operation"]
    timeout = module.params["timeout"]
    if module.check_mode:
        module.exit_json(changed=True, status=0, response={})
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
    login_redirect = f"{base_url}/commonconsole"
    bootstrap_url = (
        f"{base_url}/authenticate/login?"
        f"loginRedirect={quote(login_redirect, safe='')}"
    )
    bootstrap_request = Request(
        bootstrap_url,
        headers={"Accept": "text/html,application/xhtml+xml"},
        method="GET",
    )
    try:
        bootstrap_status, bootstrap_headers, bootstrap_response = request(
            opener,
            bootstrap_request,
            timeout,
        )
    except RuntimeError as error:
        module.fail_json(msg=f"Private console login bootstrap failed: {error}")
    if bootstrap_status not in (200, 302, 303):
        module.fail_json(
            msg=f"Private console login bootstrap returned HTTP {bootstrap_status}.",
            status=bootstrap_status,
            response=parse_json(bootstrap_response),
        )
    challenge_location = bootstrap_headers.get("Location", "")
    challenge_query = parse_qs(urlparse(challenge_location).query)
    login_account_id = (
        challenge_query.get("accountId", [account_id])[0]
        or account_id
    )
    challenge_referer = (
        urljoin(base_url + "/", challenge_location)
        if challenge_location
        else (
            f"{base_url}/authenticate-ui/challenge.html?"
            f"accountId={quote(login_account_id, safe='')}"
        )
    )
    login_url = (
        f"{base_url}/authenticate/callback/local?"
        f"accountId={quote(login_account_id, safe='')}&"
        f"loginRedirect={quote(login_redirect, safe='')}"
    )
    login_body = build_login_body(
        module.params["username"],
        module.params["password"],
    )
    login_request = Request(
        login_url,
        data=login_body,
        headers={
            "Accept": "text/html,application/xhtml+xml",
            "Content-Type": "application/x-www-form-urlencoded",
            "Origin": base_url,
            "Referer": challenge_referer,
        },
        method="POST",
    )

    try:
        login_status, login_headers, login_response = request(
            opener,
            login_request,
            timeout,
        )
    except RuntimeError as error:
        module.fail_json(msg=f"Private console login failed: {error}")
    if not ensure_session_cookie(cookie_jar, login_headers, base_url):
        module.fail_json(
            msg=(
                "Private console local login did not return a session cookie "
                f"for user {module.params['username']}."
            ),
            status=login_status,
            response=parse_login_failure(login_response),
        )

    operation_url = build_operation_url(
        base_url,
        operation,
        module.params["environment_crn"],
        module.params["cluster_id"],
    )
    operation_request = Request(
        operation_url,
        data=json.dumps(module.params["payload"], separators=(",", ":")).encode("utf-8"),
        headers={
            "Accept": "application/json, text/plain, */*",
            "Content-Type": "application/json",
            "Origin": base_url,
            "Referer": f"{base_url}/dwx/home",
        },
        method="POST",
    )
    try:
        status, _, response_body = request(opener, operation_request, timeout)
    except RuntimeError as error:
        module.fail_json(msg=f"Private DWX request failed: {error}")
    response = parse_json(response_body)
    existing_cluster_id = (
        parse_existing_cluster_id(status, response)
        if operation == "activate_environment"
        else ""
    )
    if existing_cluster_id:
        module.exit_json(
            changed=False,
            status=status,
            response=response,
            adopted=True,
            cluster_id=existing_cluster_id,
        )
    if status != 202:
        module.fail_json(
            msg=f"Private DWX request returned HTTP {status}.",
            status=status,
            response=response,
        )
    module.exit_json(
        changed=True,
        status=status,
        response=response,
        adopted=False,
    )


if __name__ == "__main__":
    main()
