import json, os, re, shutil, subprocess, threading, time, uuid
from datetime import datetime
from functools import wraps
from flask import Flask, jsonify, request, Response, send_from_directory, send_from_directory, send_from_directory

BASE = os.path.expanduser("~/paas")
TEMPLATE_DIR = os.path.join(BASE, "terraform_template")
DEPLOY_DIR = os.path.join(BASE, "deployments")
STATE_FILE = os.path.join(BASE, "state.json")
POOL_START, POOL_END = 50, 99
NETWORK = "192.168.185."

FRAMEWORKS = {"django", "flask", "nodejs", "laravel", "static"}
MACHINE_TYPES = {"lxc", "vm"}
SIZES = {
    "small":  {"cores": 1, "memory": 512,  "disk_size": 4},
    "medium": {"cores": 1, "memory": 1024, "disk_size": 6},
    "large":  {"cores": 2, "memory": 2048, "disk_size": 8},
}
NAME_RE = re.compile(r"^[a-z][a-z0-9-]{1,30}$")
BRANCH_RE = re.compile(r"^[A-Za-z0-9._/-]{1,60}$")
REPO_RE = re.compile(r"^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$")

app = Flask(__name__, static_folder=None)
lock = threading.Lock()

# ---------- Authentification HTTP Basic (optionnelle) ----------
def auth_required(f):
    @wraps(f)
    def wrapper(*a, **kw):
        user, pwd = os.environ.get("PAAS_USER"), os.environ.get("PAAS_PASSWORD")
        if user and pwd:
            c = request.authorization
            if not c or c.username != user or c.password != pwd:
                return Response("Authentification requise", 401,
                                {"WWW-Authenticate": 'Basic realm="PaaS"'})
        return f(*a, **kw)
    return wrapper

# ---------- Stockage de l'état (JSON + verrou) ----------
def load_state():
    if not os.path.exists(STATE_FILE):
        return {}
    with open(STATE_FILE) as f:
        return json.load(f)

def save_state(state):
    tmp = STATE_FILE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f, indent=2)
    os.replace(tmp, STATE_FILE)

def update(dep_id, **fields):
    with lock:
        state = load_state()
        if dep_id in state:
            state[dep_id].update(fields)
            save_state(state)

# ---------- Validation ----------
def validate(data):
    name = str(data.get("name", ""))
    machine = str(data.get("machine_type", "lxc"))
    framework = str(data.get("framework", ""))
    repo = str(data.get("repo_url", ""))
    branch = str(data.get("branch", "main"))
    size = str(data.get("size", "small"))
    if not NAME_RE.match(name):
        return "Nom invalide (minuscules, chiffres, tirets, 2 à 31 caractères)."
    if machine not in MACHINE_TYPES:
        return "Type de machine non supporté pour l'instant."
    if framework not in FRAMEWORKS:
        return "Framework non supporté."
    if not REPO_RE.match(repo):
        return "Seules les URL de la forme https://github.com/utilisateur/projet sont acceptées."
    if not BRANCH_RE.match(branch):
        return "Nom de branche invalide."
    if size not in SIZES:
        return "Taille invalide (small, medium, large)."
    return None

# ---------- Allocation d'IP ----------
def allocate_ip(state):
    used = {d["ip"] for d in state.values()}
    for n in range(POOL_START, POOL_END + 1):
        ip = f"{NETWORK}{n}"
        if ip not in used:
            return ip
    return None

# ---------- Terraform ----------
def run_tf(args, cwd, log_path):
    env = dict(os.environ, TF_IN_AUTOMATION="1", TF_INPUT="0",
               TF_PLUGIN_CACHE_DIR=os.path.expanduser("~/.terraform-cache"))
    with open(log_path, "a") as log:
        log.write(f"\n$ terraform {' '.join(args)}\n")
        log.flush()
        return subprocess.run(["terraform", *args, "-no-color"], cwd=cwd,
                              stdout=log, stderr=subprocess.STDOUT, env=env).returncode

def deploy_worker(dep_id):
    d = os.path.join(DEPLOY_DIR, dep_id)
    log = os.path.join(d, "terraform.log")
    update(dep_id, status="en cours")
    ok = run_tf(["init"], d, log) == 0 and \
         run_tf(["apply", "-auto-approve"], d, log) == 0
    update(dep_id, status="en ligne" if ok else "échec")

def destroy_worker(dep_id):
    d = os.path.join(DEPLOY_DIR, dep_id)
    log = os.path.join(d, "terraform.log")
    update(dep_id, status="suppression")
    if run_tf(["destroy", "-auto-approve"], d, log) == 0:
        with lock:
            state = load_state()
            state.pop(dep_id, None)   # libère l'IP
            save_state(state)
        shutil.rmtree(d, ignore_errors=True)
    else:
        update(dep_id, status="échec suppression")

def recover_state():
    """Au démarrage : les opérations interrompues passent en échec."""
    with lock:
        state = load_state()
        changed = False
        for d in state.values():
            if d["status"] in ("en cours", "en attente", "suppression"):
                d["status"] = "échec suppression" if d["status"] == "suppression" else "échec"
                changed = True
        if changed:
            save_state(state)

def redeploy_worker(dep_id):
    d = os.path.join(DEPLOY_DIR, dep_id)
    log = os.path.join(d, "terraform.log")
    update(dep_id, status="en cours")
    ok = run_tf(["apply", "-replace=terraform_data.provision", "-auto-approve"], d, log) == 0
    update(dep_id, status="en ligne" if ok else "échec")

def remote_commit(repo, branch):
    """Dernier commit distant de la branche (None si injoignable)."""
    try:
        out = subprocess.run(["git", "ls-remote", repo, "refs/heads/" + branch],
                             capture_output=True, text=True, timeout=20,
                             env=dict(os.environ, GIT_TERMINAL_PROMPT="0"))
        if out.returncode == 0 and out.stdout.strip():
            return out.stdout.split()[0]
    except Exception:
        pass
    return None

def poll_loop():
    while True:
        time.sleep(60)
        try:
            with lock:
                deps = [dict(d) for d in load_state().values()]
            for d in deps:
                if d["status"] != "en ligne" or not d.get("auto_update"):
                    continue
                head = remote_commit(d["repo_url"], d["branch"])
                if head is None:
                    continue
                if not d.get("commit"):
                    update(d["id"], commit=head)      # premier relevé
                elif head != d["commit"]:
                    update(d["id"], commit=head)
                    threading.Thread(target=redeploy_worker, args=(d["id"],), daemon=True).start()
        except Exception:
            pass

# ---------- Routes ----------
@app.route("/api/deploy", methods=["POST"])
@auth_required
def deploy():
    data = request.get_json(silent=True) or {}
    error = validate(data)
    if error:
        return jsonify(error=error), 400

    with lock:
        state = load_state()
        if any(d["name"] == data["name"] for d in state.values()):
            return jsonify(error="Ce nom est déjà utilisé."), 409
        ip = allocate_ip(state)
        if ip is None:
            return jsonify(error="Plus d'adresse IP disponible."), 503
        dep_id = uuid.uuid4().hex[:8]
        size = data.get("size", "small")
        state[dep_id] = {
            "id": dep_id, "name": data["name"], "machine_type": data.get("machine_type", "lxc"),
            "framework": data["framework"], "repo_url": data["repo_url"],
            "branch": data.get("branch", "main"), "size": size, "ip": ip,
            "url": f"http://{ip}", "status": "en attente",
            "created": datetime.now().isoformat(timespec="seconds"),
        }
        save_state(state)

    d = os.path.join(DEPLOY_DIR, dep_id)
    os.makedirs(d)
    for fname in os.listdir(TEMPLATE_DIR):
        if fname.endswith((".tf", ".sh")) or fname == ".terraform.lock.hcl":
            shutil.copy(os.path.join(TEMPLATE_DIR, fname), d)
    tfvars = {"hostname": data["name"], "ip_address": ip,
              "framework": data["framework"], "repo_url": data["repo_url"],
              "branch": data.get("branch", "main"), "machine_type": data.get("machine_type", "lxc"), **SIZES[size]}
    with open(os.path.join(d, "terraform.tfvars.json"), "w") as f:
        json.dump(tfvars, f)   # aucun secret ici : le token reste dans l'environnement

    threading.Thread(target=deploy_worker, args=(dep_id,), daemon=True).start()
    return jsonify(state[dep_id]), 202

@app.route("/api/deployments")
@auth_required
def list_deployments():
    with lock:
        return jsonify(list(load_state().values()))

@app.route("/api/deployments/<dep_id>")
@auth_required
def get_deployment(dep_id):
    with lock:
        dep = load_state().get(dep_id)
    return (jsonify(dep), 200) if dep else (jsonify(error="Introuvable"), 404)

@app.route("/api/deployments/<dep_id>/logs")
@auth_required
def logs(dep_id):
    if not re.match(r"^[0-9a-f]{8}$", dep_id):
        return jsonify(error="Identifiant invalide"), 400
    path = os.path.join(DEPLOY_DIR, dep_id, "terraform.log")
    if not os.path.exists(path):
        return jsonify(logs=""), 200
    with open(path, errors="replace") as f:
        return jsonify(logs="".join(f.readlines()[-200:]))

@app.route("/api/deployments/<dep_id>", methods=["DELETE"])
@auth_required
def delete(dep_id):
    with lock:
        dep = load_state().get(dep_id)
    if not dep:
        return jsonify(error="Introuvable"), 404
    if dep["status"] in ("en cours", "suppression"):
        return jsonify(error="Opération en cours, réessayez plus tard."), 409
    threading.Thread(target=destroy_worker, args=(dep_id,), daemon=True).start()
    return jsonify(message="Suppression lancée"), 202

@app.route("/")
@auth_required
def index():
    return send_from_directory(os.path.join(os.path.dirname(os.path.abspath(__file__)), "static"), "index.html")

@app.route("/api/deployments/<dep_id>/redeploy", methods=["POST"])
@auth_required
def redeploy(dep_id):
    if not re.match(r"^[0-9a-f]{8}$", dep_id):
        return jsonify(error="Identifiant invalide"), 400
    with lock:
        dep = load_state().get(dep_id)
    if not dep:
        return jsonify(error="Introuvable"), 404
    if dep["status"] != "en ligne":
        return jsonify(error="Seule une application en ligne peut être mise à jour."), 409
    threading.Thread(target=redeploy_worker, args=(dep_id,), daemon=True).start()
    return jsonify(message="Mise à jour lancée"), 202

@app.route("/api/deployments/<dep_id>/auto", methods=["POST"])
@auth_required
def set_auto(dep_id):
    if not re.match(r"^[0-9a-f]{8}$", dep_id):
        return jsonify(error="Identifiant invalide"), 400
    with lock:
        dep = load_state().get(dep_id)
    if not dep:
        return jsonify(error="Introuvable"), 404
    enabled = bool((request.get_json(silent=True) or {}).get("enabled"))
    fields = {"auto_update": enabled}
    if enabled:
        fields["commit"] = remote_commit(dep["repo_url"], dep["branch"])
    update(dep_id, **fields)
    return jsonify(auto_update=enabled), 200

if __name__ == "__main__":
    recover_state()
    threading.Thread(target=poll_loop, daemon=True).start()
    app.run(host="0.0.0.0", port=5000, threaded=True)
