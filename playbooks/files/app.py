import os
from flask import Flask, request, jsonify
from pymongo import MongoClient
from bson.objectid import ObjectId

app = Flask(__name__)

def get_db():
    host = os.environ.get("MONGO_HOST", "localhost")
    port = int(os.environ.get("MONGO_PORT", 27017))
    db_name = os.environ.get("MONGO_DB", "appdb")
    user = os.environ.get("MONGO_USER", "appuser")
    password = os.environ.get("MONGO_PASSWORD", "")
    uri = f"mongodb://{user}:{password}@{host}:{port}/{db_name}?authSource={db_name}"
    client = MongoClient(uri)
    return client[db_name]

@app.route("/")
def index():
    return "<h1>App Funcionando</h1><p>Use POST /mensagem para inserir.</p>"

@app.route("/mensagem", methods=["POST"])
def inserir():
    dados = request.get_json()
    conteudo = dados.get("conteudo", "sem conteudo")
    db = get_db()
    result = db.mensagens.insert_one({"conteudo": conteudo})
    return jsonify({"status": "ok", "id": str(result.inserted_id)}), 201

@app.route("/mensagens", methods=["GET"])
def listar():
    db = get_db()
    docs = list(db.mensagens.find({}, {"_id": 1, "conteudo": 1}))
    return jsonify([
        {"id": str(d["_id"]), "conteudo": d["conteudo"]}
        for d in docs
    ])

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)