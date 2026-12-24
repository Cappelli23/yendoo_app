
const { onCall, HttpsError } = require("firebase-functions/v2/https");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore } = require("firebase-admin/firestore");

initializeApp();

const db = getFirestore();

const TARIFAS = [
  80, 100, 120, 140, 160, 180, 200, 220, 240,
];

function calcularTarifa(distanciaKm) {
  if (
    typeof distanciaKm !== "number" ||
    !Number.isFinite(distanciaKm) ||
    distanciaKm < 0 ||
    distanciaKm > 8.5
  ) {
    throw new HttpsError(
      "invalid-argument",
      "La distancia debe estar entre 0 y 8.5 km."
    );
  }

  const tramo = Math.max(1, Math.ceil(distanciaKm));
  return TARIFAS[tramo - 1];
}


function calcularDistanciaKm(origen, destino) {
  const validar = (punto) =>
    punto &&
    typeof punto.lat === "number" &&
    typeof punto.lng === "number" &&
    Number.isFinite(punto.lat) &&
    Number.isFinite(punto.lng) &&
    Math.abs(punto.lat) <= 90 &&
    Math.abs(punto.lng) <= 180;

  if (!validar(origen) || !validar(destino)) {
    throw new HttpsError(
      "invalid-argument",
      "Las coordenadas del envío no son válidas."
    );
  }

  const rad = (grados) => grados * Math.PI / 180;
  const dLat = rad(destino.lat - origen.lat);
  const dLng = rad(destino.lng - origen.lng);

  const a =
    Math.sin(dLat / 2) ** 2 +
    Math.cos(rad(origen.lat)) *
      Math.cos(rad(destino.lat)) *
      Math.sin(dLng / 2) ** 2;

  const distanciaMetros =
    6371000 * 2 * Math.atan2(
      Math.sqrt(a),
      Math.sqrt(Math.max(0, 1 - a))
    );

  // Misma presentación de distancia en tramos de 100 metros.
  return Math.ceil(distanciaMetros / 100) / 10;
}

function coordenadaLluviaValida(punto) {
  return punto &&
    Number.isFinite(punto.lat) &&
    Number.isFinite(punto.lng) &&
    Math.abs(punto.lat) <= 90 &&
    Math.abs(punto.lng) <= 180;
}

function puntoEnZonaLluvia(punto, poligono) {
  let dentro = false;

  const x = punto.lng;
  const y = punto.lat;
  const epsilon = 1e-10;

  for (
    let i = 0, j = poligono.length - 1;
    i < poligono.length;
    j = i++
  ) {
    const a = poligono[i];
    const b = poligono[j];

    const cruz =
      (x - a.lng) * (b.lat - a.lat) -
      (y - a.lat) * (b.lng - a.lng);

    // Incluye puntos ubicados sobre el limite de la zona.
    if (
      Math.abs(cruz) <= epsilon &&
      x >= Math.min(a.lng, b.lng) - epsilon &&
      x <= Math.max(a.lng, b.lng) + epsilon &&
      y >= Math.min(a.lat, b.lat) - epsilon &&
      y <= Math.max(a.lat, b.lat) + epsilon
    ) {
      return true;
    }

    if (
      (a.lat > y) !== (b.lat > y) &&
      x < (b.lng - a.lng) * (y - a.lat) /
        (b.lat - a.lat) + a.lng
    ) {
      dentro = !dentro;
    }
  }

  return dentro;
}

async function calcularPlusLluvia(txn, origen, destino) {
  const zonas = await txn.get(
    db.collection("zonasLluvia").where("activo", "==", true)
  );

  let plus = 0;

  for (const doc of zonas.docs) {
    const zona = doc.data();
    const puntos = zona.puntos;
    const importe = zona.plus;

    if (
      !Array.isArray(puntos) ||
      puntos.length < 3 ||
      puntos.length > 200 ||
      !puntos.every(coordenadaLluviaValida) ||
      !Number.isSafeInteger(importe) ||
      importe < 1 ||
      importe > 1000
    ) {
      throw new HttpsError(
        "failed-precondition",
        "Configuracion de lluvia invalida. Contacta a Yendo."
      );
    }

    if (
      puntoEnZonaLluvia(origen, puntos) ||
      puntoEnZonaLluvia(destino, puntos)
    ) {
      plus = Math.max(plus, importe);
    }
  }

  return plus;
}

async function calcularImportesYendo(txn, tarifaBase, plusLluvia) {
  const configRef = db
    .collection("configuracionYendo")
    .doc("feriados");

  const configSnap = await txn.get(configRef);
  const config = configSnap.data() || {};

  const feriadoActivo = config.activo === true;
  const porcentaje = feriadoActivo ? config.porcentaje : 100;

  if (
    !Number.isSafeInteger(porcentaje) ||
    porcentaje < 100 ||
    porcentaje > 300
  ) {
    throw new HttpsError(
      "failed-precondition",
      "La tarifa de feriados no esta configurada correctamente."
    );
  }

  const tarifaFeriado = Math.round(
    tarifaBase * porcentaje / 100
  );

  const recargoFeriado = tarifaFeriado - tarifaBase;

  const gananciaAdmin = Math.floor(
    15 * porcentaje / 100
  );

  const costoEnvio = tarifaFeriado + plusLluvia;

  const montoCadete = costoEnvio - gananciaAdmin;

  return {
    feriadoActivo,
    porcentajeFeriado: porcentaje,
    recargoFeriado,
    costoEnvio,
    gananciaAdmin,
    montoCadete,
  };
}

exports.cotizarPedidoYendo = onCall(
  {
    region: "southamerica-east1",
    maxInstances: 10,
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "Debes iniciar sesion."
      );
    }

    const destino = request.data?.ubicacionDestino;

    if (!coordenadaLluviaValida(destino)) {
      throw new HttpsError(
        "invalid-argument",
        "Ubicacion de destino invalida."
      );
    }

    const localRef =
      db.collection("usuarios").doc(request.auth.uid);

    return db.runTransaction(async (txn) => {
      const snap = await txn.get(localRef);

      if (!snap.exists || snap.get("rol") !== "local") {
        throw new HttpsError(
          "permission-denied",
          "Operacion exclusiva para locales."
        );
      }

      const origen = snap.get("ubicacion");

      if (!coordenadaLluviaValida(origen)) {
        throw new HttpsError(
          "failed-precondition",
          "El local no tiene una ubicacion valida."
        );
      }

      const distanciaKm = calcularDistanciaKm(origen, destino);
      const tarifaBase = calcularTarifa(distanciaKm);
      const plusLluvia = await calcularPlusLluvia(
        txn, origen, destino
      );

      const importes = await calcularImportesYendo(
        txn, tarifaBase, plusLluvia
      );

      return {
        distanciaKm,
        tarifaBase,
        plusLluvia,
        ...importes,
      };
    });
  }
);

exports.consultarPrepagoYendo = onCall(
  {
    region: "southamerica-east1",
    maxInstances: 10,
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "Debés iniciar sesión."
      );
    }

    const uid = request.auth.uid;
    const localSnap = await db.collection("usuarios").doc(uid).get();

    if (!localSnap.exists || localSnap.get("rol") !== "local") {
      throw new HttpsError(
        "permission-denied",
        "Esta operación es exclusiva para locales."
      );
    }

    const local = localSnap.data();
    const prepagoActivo = local.saldoPrepagoActivo === true;

    return {
      prepagoActivo,
      saldo: prepagoActivo ? local.saldo ?? 0 : null,
    };
  }
);
exports.crearPedidoYendo = onCall(
  {
    region: "southamerica-east1",
    maxInstances: 10,
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError(
        "unauthenticated",
        "Debés iniciar sesión."
      );
    }

    const uid = request.auth.uid;
    const datos = request.data || {};

    const {
      orderId,
      tipo,
      cliente,
      telefonoCliente,
      ubicacionDestino,
      cadetesAsignados,
      tiempoPreparacion,
    } = datos;

    if (
      typeof orderId !== "string" ||
      !/^[a-zA-Z0-9_-]{10,100}$/.test(orderId)
    ) {
      throw new HttpsError(
        "invalid-argument",
        "Identificador de pedido inválido."
      );
    }

    if (tipo !== "normal" && tipo !== "personalizado") {
      throw new HttpsError(
        "invalid-argument",
        "Tipo de pedido inválido."
      );
    }

    if (
      typeof cliente !== "string" ||
      !cliente.trim() ||
      cliente.length > 150 ||
      typeof telefonoCliente !== "string" ||
      !telefonoCliente.trim() ||
      telefonoCliente.length > 40
    ) {
      throw new HttpsError(
        "invalid-argument",
        "Datos del cliente inválidos."
      );
    }

    const validarCoordenadas = (punto) =>
      punto &&
      typeof punto.lat === "number" &&
      typeof punto.lng === "number" &&
      Number.isFinite(punto.lat) &&
      Number.isFinite(punto.lng) &&
      Math.abs(punto.lat) <= 90 &&
      Math.abs(punto.lng) <= 180;

    if (!validarCoordenadas(ubicacionDestino)) {
      throw new HttpsError(
        "invalid-argument",
        "Ubicación de destino inválida."
      );
    }

    if (tipo === "personalizado") {
      if (
        !Array.isArray(cadetesAsignados) ||
        cadetesAsignados.length < 1 ||
        cadetesAsignados.length > 12 ||
        !cadetesAsignados.every(
          (id) => typeof id === "string" && id.length > 0
        ) ||
        new Set(cadetesAsignados).size !== cadetesAsignados.length
      ) {
        throw new HttpsError(
          "invalid-argument",
          "Seleccioná entre 1 y 12 cadetes diferentes."
        );
      }

      if (
        !Number.isInteger(tiempoPreparacion) ||
        tiempoPreparacion < 5 ||
        tiempoPreparacion > 30
      ) {
        throw new HttpsError(
          "invalid-argument",
          "Tiempo de preparación inválido."
        );
      }
    }

    const localRef = db.collection("usuarios").doc(uid);
    const pedidoRef = db.collection("pedidosEnCurso").doc(orderId);

    const pedidoWebId = datos.pedidoWebId;
    const esWeb = pedidoWebId !== undefined;
    let pedidoWebRef = null;

    if (esWeb) {
      if (
        typeof pedidoWebId !== "string" ||
        !/^[a-zA-Z0-9_-]{10,100}$/.test(pedidoWebId) ||
        orderId !== `${uid}_${pedidoWebId}` ||
        tipo !== "personalizado" ||
        !Number.isSafeInteger(datos.costoEsperado) ||
        (datos.costoEsperado < 80 || datos.costoEsperado > 1720)
      ) {
        throw new HttpsError(
          "invalid-argument",
          "Datos de derivacion web invalidos."
        );
      }

      pedidoWebRef = db
        .collection("yendo_pedidos_locales")
        .doc(uid)
        .collection("pedidos_web")
        .doc(pedidoWebId);
    }

    return await db.runTransaction(async (txn) => {
      const pedidoExistente = await txn.get(pedidoRef);

      if (esWeb) {
        const usuarioWeb = await txn.get(localRef);

        if (!usuarioWeb.exists || usuarioWeb.get("rol") !== "local") {
          throw new HttpsError(
            "permission-denied",
            "Operacion exclusiva para locales."
          );
        }

        const tiendaRef = db
          .collection("yendo_pedidos_locales")
          .doc(uid);

        const tiendaSnap = await txn.get(tiendaRef);
        const webSnap = await txn.get(pedidoWebRef);

        if (!tiendaSnap.exists || tiendaSnap.get("habilitado") !== true) {
          throw new HttpsError(
            "failed-precondition",
            "La tienda web no esta habilitada."
          );
        }

        if (!webSnap.exists) {
          throw new HttpsError(
            "not-found",
            "El pedido web no existe."
          );
        }

        const web = webSnap.data();

        if (web.derivadoYendo === true) {
          if (web.pedidoYendoId !== orderId) {
            throw new HttpsError(
              "failed-precondition",
              "El pedido ya tiene otro envio registrado."
            );
          }

          return {
            creado: false,
            pedidoId: orderId,
            derivadoYendo: true,
            costoEnvio: web.costoYendo,
          };
        }

        if (
          web.modalidadEntrega != null ||
          !["aceptado", "preparando", "listo"].includes(web.estado)
        ) {
          throw new HttpsError(
            "failed-precondition",
            "El pedido no esta disponible para derivar."
          );
        }

        const movimientoWeb = await txn.get(
          localRef.collection("movimientosSaldo")
            .doc(`pedido_${orderId}`)
        );

        if (pedidoExistente.exists || movimientoWeb.exists) {
          throw new HttpsError(
            "already-exists",
            "Ya existe un envio o cobro asociado. Contacta a Yendo."
          );
        }

        const geo = web.clienteUbicacion;
        const destinoWeb = web.ubicacionDestino || {
          lat: geo?.latitude ?? geo?.lat ?? web.clienteLat,
          lng: geo?.longitude ?? geo?.lng ?? web.clienteLng,
        };

        const nombreWeb = web.clienteNombre ?? web.cliente;
        const telefonoWeb =
          web.clienteTelefono ?? web.telefonoCliente ?? web.telefono;

        if (
          typeof nombreWeb !== "string" ||
          typeof telefonoWeb !== "string" ||
          nombreWeb.trim() !== cliente.trim() ||
          telefonoWeb.trim() !== telefonoCliente.trim() ||
          destinoWeb.lat !== ubicacionDestino.lat ||
          destinoWeb.lng !== ubicacionDestino.lng
        ) {
          throw new HttpsError(
            "failed-precondition",
            "Los datos del pedido web no coinciden."
          );
        }
      }

      if (pedidoExistente.exists) {
        if (pedidoExistente.get("idLocal") !== uid) {
          throw new HttpsError(
            "permission-denied",
            "El identificador pertenece a otro local."
          );
        }

        return {
          creado: false,
          pedidoId: orderId,
          mensaje: "Este pedido ya fue confirmado.",
        };
      }

      const localSnap = await txn.get(localRef);

      if (
        !localSnap.exists ||
        localSnap.get("rol") !== "local"
      ) {
        throw new HttpsError(
          "permission-denied",
          "Solo los locales pueden generar pedidos."
        );
      }

      const local = localSnap.data();
      const origen = local.ubicacion;

      if (!validarCoordenadas(origen)) {
        throw new HttpsError(
          "failed-precondition",
          "El local no tiene una ubicación válida."
        );
      }

      const distanciaKm = calcularDistanciaKm(
        origen,
        ubicacionDestino
      );

      const tarifaBase = calcularTarifa(distanciaKm);

      const plusLluvia = await calcularPlusLluvia(
        txn, origen, ubicacionDestino
      );

      const {
        feriadoActivo,
        porcentajeFeriado,
        recargoFeriado,
        costoEnvio,
        gananciaAdmin,
        montoCadete,
      } = await calcularImportesYendo(
        txn, tarifaBase, plusLluvia
      );

      if (
        (esWeb || plusLluvia > 0 || recargoFeriado > 0 || datos.costoEsperado !== undefined) &&
        datos.costoEsperado !== costoEnvio
      ) {
        throw new HttpsError(
          "failed-precondition",
          `La tarifa actual es $${costoEnvio}. Actualiza y confirma nuevamente.`
        );
      }


      const pedidoData = {
        clientOrderId: orderId,
        idLocal: uid,
        cliente: cliente.trim(),
        telefonoCliente: telefonoCliente.trim(),
        estado: "pendiente",
        tipo,
        fechaCreado: new Date(),
        ubicacionOrigen: {
          lat: origen.lat,
          lng: origen.lng,
        },
        ubicacionDestino: {
          lat: ubicacionDestino.lat,
          lng: ubicacionDestino.lng,
        },
        distanciaKmMostrable: distanciaKm,
        distanciaKmReal: distanciaKm,
        distancia_km: distanciaKm,
        montoCadete,
        montoGananciaAdmin: gananciaAdmin,
        montoTotal: costoEnvio,
        tarifaBase,
        plusLluvia,
        feriadoActivo,
        porcentajeFeriado,
        recargoFeriado,
      };

      if (tipo === "personalizado") {
        const favoritos = local.cadetesFavoritos;

        if (
          !Array.isArray(favoritos) ||
          !cadetesAsignados.every((id) => favoritos.includes(id))
        ) {
          throw new HttpsError(
            "permission-denied",
            "Hay cadetes seleccionados que no pertenecen a los favoritos del local."
          );
        }

        Object.assign(pedidoData, {
          tiempoPreparacion,
          descripcion: "Pedido personalizado desde mapa",
          cadetesAsignados,
          localNombre: local.nombre || "Local",
          kmTarifaLocal: distanciaKm,
          kmTarifaCadete: distanciaKm,
          asignado: null,
        });
      }

      if (local.saldoPrepagoActivo !== true) {
  throw new HttpsError(
    "failed-precondition",
    "El sistema prepago no está habilitado para este local. Contactá a Yendo."
  );
}

{
        const saldoActual = local.saldo;

        if (
          typeof saldoActual !== "number" ||
          !Number.isSafeInteger(saldoActual) ||
          saldoActual < 0
        ) {
          throw new HttpsError(
            "failed-precondition",
            "Saldo inválido. Contactá a Yendo."
          );
        }

        if (saldoActual < costoEnvio) {
          throw new HttpsError(
            "failed-precondition",
            `Saldo insuficiente. Tenés $${saldoActual} y el envío cuesta $${costoEnvio}.`
          );
        }

        const saldoNuevo = saldoActual - costoEnvio;

        const movimientoRef = localRef
          .collection("movimientosSaldo")
          .doc(`pedido_${orderId}`);

        txn.update(localRef, {
          saldo: saldoNuevo,
        });

        txn.set(movimientoRef, {
          tipo: "descuento_pedido",
          pedidoId: orderId,
          monto: -costoEnvio,
          tarifaBase,
          plusLluvia,
          feriadoActivo,
          porcentajeFeriado,
          recargoFeriado,
          montoCadete,
          montoGananciaAdmin: gananciaAdmin,
          saldoAnterior: saldoActual,
          saldoNuevo,
          fecha: new Date(),
        });
      }

      txn.create(pedidoRef, pedidoData);

      if (esWeb) {
        txn.update(pedidoWebRef, {
          modalidadEntrega: "yendo",
          derivadoYendo: true,
          pedidoYendoId: orderId,
          costoYendo: costoEnvio,
          plusLluviaYendo: plusLluvia,
          feriadoActivoYendo: feriadoActivo,
          porcentajeFeriadoYendo: porcentajeFeriado,
          recargoFeriadoYendo: recargoFeriado,
          derivadoAt: new Date(),
          actualizadoAt: new Date(),
        });
      }

      return {
        creado: true,
        pedidoId: orderId,
        costoEnvio,
        tarifaBase,
        plusLluvia,
        feriadoActivo,
        porcentajeFeriado,
        recargoFeriado,
        montoCadete,
        montoGananciaAdmin: gananciaAdmin,
        distanciaKm,
        prepagoActivo: local.saldoPrepagoActivo === true,
      };
    });
  }
);
exports.cancelarPedidoYendo = onCall(
  {
    region: "southamerica-east1",
    maxInstances: 10,
  },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Debés iniciar sesión.");
    }

    const uid = request.auth.uid;
    const pedidoId = request.data?.pedidoId;

    if (
      typeof pedidoId !== "string" ||
      !/^[a-zA-Z0-9_-]{10,100}$/.test(pedidoId)
    ) {
      throw new HttpsError("invalid-argument", "Pedido inválido.");
    }

    const pedidoRef = db.collection("pedidosEnCurso").doc(pedidoId);
    const localRef = db.collection("usuarios").doc(uid);
    const movimientoRef = localRef
      .collection("movimientosSaldo")
      .doc(`pedido_${pedidoId}`);
    const devolucionRef = localRef
      .collection("movimientosSaldo")
      .doc(`devolucion_${pedidoId}`);

    return await db.runTransaction(async (txn) => {
      const pedidoSnap = await txn.get(pedidoRef);

      if (!pedidoSnap.exists) {
        throw new HttpsError("not-found", "El pedido ya no existe.");
      }

      const pedido = pedidoSnap.data();

      if (pedido.idLocal !== uid) {
        throw new HttpsError(
          "permission-denied",
          "Este pedido no pertenece a tu local."
        );
      }

      if (pedido.estado !== "pendiente" || pedido.asignado) {
        throw new HttpsError(
          "failed-precondition",
          "El pedido ya fue aceptado y no se puede eliminar."
        );
      }

      const movimientoSnap = await txn.get(movimientoRef);
      const devolucionSnap = await txn.get(devolucionRef);

      if (devolucionSnap.exists) {
        throw new HttpsError(
          "failed-precondition",
          "Este pedido ya tiene una devolución registrada."
        );
      }

      let devolucion = 0;

      if (movimientoSnap.exists) {
        const movimiento = movimientoSnap.data();
        const montoDescontado = movimiento.monto;

        if (
          movimiento.tipo !== "descuento_pedido" ||
          !Number.isSafeInteger(montoDescontado) ||
          montoDescontado >= 0
        ) {
          throw new HttpsError(
            "failed-precondition",
            "El descuento original no es válido."
          );
        }

        devolucion = -montoDescontado;

        const localSnap = await txn.get(localRef);

        if (!localSnap.exists) {
          throw new HttpsError(
            "not-found",
            "No se encontró el local."
          );
        }

        const saldoActual = localSnap.get("saldo");

        if (
          !Number.isSafeInteger(saldoActual) ||
          saldoActual < 0 ||
          !Number.isSafeInteger(saldoActual + devolucion)
        ) {
          throw new HttpsError(
            "failed-precondition",
            "El saldo del local no es válido."
          );
        }

        const saldoNuevo = saldoActual + devolucion;

        txn.update(localRef, { saldo: saldoNuevo });

        txn.create(devolucionRef, {
          tipo: "devolucion_pedido",
          pedidoId,
          monto: devolucion,
          saldoAnterior: saldoActual,
          saldoNuevo,
          fecha: new Date(),
        });
      }

      txn.delete(pedidoRef);

      return {
        eliminado: true,
        pedidoId,
        devolucion,
      };
    });
  }
);

exports.aceptarPedidoWeb = onCall(
  { region: "southamerica-east1", maxInstances: 10 },
  async (request) => {
    if (!request.auth) {
      throw new HttpsError("unauthenticated", "Inicia sesion.");
    }

    const uid = request.auth.uid;
    const pedidoId = request.data?.pedidoId;

    if (
      typeof pedidoId !== "string" ||
      !/^[a-zA-Z0-9_-]{10,100}$/.test(pedidoId)
    ) {
      throw new HttpsError("invalid-argument", "Pedido invalido.");
    }

    const localRef = db.collection("usuarios").doc(uid);
    const tiendaRef = db.collection("yendo_pedidos_locales").doc(uid);
    const pedidoRef = tiendaRef.collection("pedidos_web").doc(pedidoId);

    const movimientoRef = localRef
      .collection("movimientosSaldo")
      .doc(`comision_web_${pedidoId}`);

    function centavos(valor) {
      if (
        typeof valor !== "number" ||
        !Number.isFinite(valor) ||
        valor < 0
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Importe del pedido invalido."
        );
      }

      const monto = Math.round(valor * 100);

      if (
        !Number.isSafeInteger(monto) ||
        Math.abs(valor * 100 - monto) > 0.000001
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Importe del pedido invalido."
        );
      }

      return monto;
    }

    return db.runTransaction(async (tx) => {
      const [localSnap, tiendaSnap, pedidoSnap, movimientoSnap] =
        await Promise.all([
          tx.get(localRef),
          tx.get(tiendaRef),
          tx.get(pedidoRef),
          tx.get(movimientoRef),
        ]);

      if (!localSnap.exists || localSnap.get("rol") !== "local") {
        throw new HttpsError(
          "permission-denied",
          "Operacion exclusiva para comercios."
        );
      }

      if (!pedidoSnap.exists) {
        throw new HttpsError("not-found", "El pedido no existe.");
      }

      const pedido = pedidoSnap.data();

      if (
        movimientoSnap.exists &&
        pedido.comisionWebRegistrada === true
      ) {
        return {
          aceptado: true,
          nuevo: false,
          comision: pedido.comisionWebMonto,
        };
      }

      if (
        movimientoSnap.exists ||
        pedido.comisionWebRegistrada === true ||
        pedido.estado !== "nuevo" ||
        pedido.localId !== uid ||
        pedido.origen !== "web"
      ) {
        throw new HttpsError(
          "failed-precondition",
          "El pedido ya fue procesado o no esta disponible."
        );
      }

      if (
        !tiendaSnap.exists ||
        tiendaSnap.get("habilitado") !== true
      ) {
        throw new HttpsError(
          "failed-precondition",
          "La tienda no esta habilitada."
        );
      }

      const porcentaje =
        tiendaSnap.get("comisionWebPorcentaje") ?? 1;

      if (
        typeof porcentaje !== "number" ||
        !Number.isFinite(porcentaje) ||
        porcentaje < 0 ||
        porcentaje > 100
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Comision mal configurada."
        );
      }

      const items = pedido.items;

      if (
        !Array.isArray(items) ||
        items.length < 1 ||
        items.length > 100
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Productos del pedido invalidos."
        );
      }

      for (const item of items) {
        if (
          !item ||
          typeof item.productoId !== "string" ||
          !/^[a-zA-Z0-9_-]{1,150}$/.test(item.productoId) ||
          !Number.isInteger(item.cantidad) ||
          item.cantidad < 1 ||
          item.cantidad > 99
        ) {
          throw new HttpsError(
            "failed-precondition",
            "Producto o cantidad invalida."
          );
        }
      }

      const productos = await Promise.all(
        items.map((item) =>
          tx.get(
            tiendaRef.collection("productos").doc(item.productoId)
          )
        )
      );

      let subtotal = 0;

      for (let i = 0; i < items.length; i++) {
        const item = items[i];
        const producto = productos[i];

        if (
          !producto.exists ||
          producto.get("disponible") === false
        ) {
          throw new HttpsError(
            "failed-precondition",
            "Un producto ya no esta disponible."
          );
        }

        let precio = centavos(producto.get("precio"));

        const extrasElegidos =
          item.extras === undefined ? [] : item.extras;

        const extrasDisponibles = producto.get("extras") ?? [];

        if (
          !Array.isArray(extrasElegidos) ||
          extrasElegidos.length > 30 ||
          (
            extrasElegidos.length > 0 &&
            (
              producto.get("extrasHabilitados") === false ||
              !Array.isArray(extrasDisponibles)
            )
          )
        ) {
          throw new HttpsError(
            "failed-precondition",
            "Los extras del producto no estan disponibles."
          );
        }

        const idsExtras = new Set();

        for (const extra of extrasElegidos) {
          if (
            !extra ||
            typeof extra.id !== "string" ||
            !/^[a-zA-Z0-9_-]{1,150}$/.test(extra.id) ||
            idsExtras.has(extra.id)
          ) {
            throw new HttpsError(
              "failed-precondition",
              "Extra invalido o repetido."
            );
          }

          idsExtras.add(extra.id);

          const coincidencias = extrasDisponibles.filter(
            (e) => e && e.id === extra.id
          );

          const original = coincidencias[0];

          if (
            coincidencias.length !== 1 ||
            !original ||
            typeof original.nombre !== "string" ||
            extra.nombre !== original.nombre.trim() ||
            !Number.isSafeInteger(original.precio) ||
            original.precio < 0 ||
            original.precio > 100000 ||
            extra.precio !== original.precio
          ) {
            throw new HttpsError(
              "failed-precondition",
              "Un extra cambio de precio o ya no esta disponible."
            );
          }

          precio += centavos(original.precio);
        }

        const importe = precio * item.cantidad;

        if (
          !Number.isSafeInteger(precio) ||
          !Number.isSafeInteger(importe) ||
          (
            item.precio !== undefined &&
            centavos(item.precio) !== precio
          )
        ) {
          throw new HttpsError(
            "failed-precondition",
            "Importe del producto invalido."
          );
        }

        if (
          centavos(item.precioUnitario) !== precio ||
          centavos(item.subtotal) !== importe ||
          item.nombre !== String(producto.get("nombre") ?? "").trim()
        ) {
          throw new HttpsError(
            "failed-precondition",
            "Un producto cambio de precio o tiene datos invalidos."
          );
        }

        subtotal += importe;
      }

      const envio = centavos(pedido.costoEnvio);

      if (
        !Number.isSafeInteger(subtotal) ||
        centavos(pedido.subtotal) !== subtotal ||
        centavos(pedido.total) !== subtotal + envio
      ) {
        throw new HttpsError(
          "failed-precondition",
          "El total del pedido no coincide."
        );
      }

      // Comision redondeada a pesos enteros.
      // No incluye el costo del envio.
      const comision = Math.round(
        subtotal * porcentaje / 10000
      );

      const saldo = localSnap.get("saldo");

      if (
        !Number.isSafeInteger(saldo) ||
        saldo < 0
      ) {
        throw new HttpsError(
          "failed-precondition",
          "Saldo prepago invalido."
        );
      }

      if (
        comision > 0 &&
        localSnap.get("saldoPrepagoActivo") !== true
      ) {
        throw new HttpsError(
          "failed-precondition",
          "El prepago no esta habilitado."
        );
      }

      if (saldo < comision) {
        throw new HttpsError(
          "failed-precondition",
          `Saldo insuficiente. Comision: $${comision}. Saldo: $${saldo}.`
        );
      }

      const saldoNuevo = saldo - comision;
      const fecha = new Date();

      if (comision > 0) {
        tx.update(localRef, {
          saldo: saldoNuevo,
        });
      }

      tx.create(movimientoRef, {
        tipo: "comision_web",
        pedidoId: pedidoId,
        monto: -comision,
        saldoAnterior: saldo,
        saldoNuevo: saldoNuevo,
        subtotal: subtotal / 100,
        porcentaje: porcentaje,
        fecha: fecha,
      });

      tx.update(pedidoRef, {
        estado: "aceptado",
        aceptadoAt: fecha,
        actualizadoAt: fecha,
        comisionWebRegistrada: true,
        comisionWebPorcentaje: porcentaje,
        comisionWebMonto: comision,
      });

      return {
        aceptado: true,
        nuevo: true,
        comision: comision,
      };
    });
  }
);
