(() => {
  let client = null;
  let reservedSpotsChannel = null;

  function getClient() {
    if (client) return client;

    const config = window.SIEU_CONFIG;
    if (!window.supabase || typeof window.supabase.createClient !== "function") {
      throw new Error("No se pudo cargar Supabase. Revisa tu conexión a internet e inténtalo de nuevo.");
    }
    if (!config
      || typeof config.url !== "string"
      || !config.url.startsWith("https://")
      || typeof config.anonKey !== "string"
      || !config.anonKey
      || config.anonKey === "PEGA_AQUI_TU_CLAVE_PUBLICA") {
      throw new Error("Falta configurar la URL y la clave pública de Supabase en supabase-config.js.");
    }

    client = window.supabase.createClient(config.url, config.anonKey);
    return client;
  }

  async function getData(request) {
    const { data, error } = await request;
    if (error) throw error;
    return data;
  }

  async function getProfile(database, userId) {
    try {
      return await getData(
        database.from("profiles").select("matricula").eq("id", userId).single()
      );
    } catch (error) {
      if (error && error.code === "PGRST116") {
        throw new Error("La cuenta no tiene matrícula habilitada en la base de datos. Solicita apoyo al administrador.");
      }
      throw error;
    }
  }

  async function clearSessionAndThrow(database, error) {
    const { error: signOutError } = await database.auth.signOut();
    if (signOutError) {
      const originalMessage = error && error.message ? error.message : "Error de perfil.";
      throw new Error(`${originalMessage} No se pudo cerrar la sesión: ${signOutError.message}`);
    }
    throw error;
  }

  async function signIn(matricula, password) {
    const database = getClient();
    const emailDomain = window.SIEU_CONFIG.emailDomain;
    if (typeof emailDomain !== "string" || !/^[a-z0-9.-]+$/i.test(emailDomain)) {
      throw new Error("Falta configurar el dominio de correo en supabase-config.js.");
    }
    const { data, error } = await database.auth.signInWithPassword({
      email: `${matricula}@${emailDomain}`,
      password
    });
    if (error) throw error;

    try {
      const profile = await getProfile(database, data.user.id);
      if (profile.matricula !== matricula) {
        throw new Error("La matrícula no coincide con el perfil registrado.");
      }
      return { id: data.user.id, matricula: profile.matricula };
    } catch (error) {
      return clearSessionAndThrow(database, error);
    }
  }

  async function getSessionUser() {
    const database = getClient();
    const { data, error } = await database.auth.getSession();
    if (error) throw error;
    if (!data.session) return null;

    try {
      const profile = await getProfile(database, data.session.user.id);
      return { id: data.session.user.id, matricula: profile.matricula };
    } catch (error) {
      return clearSessionAndThrow(database, error);
    }
  }

  async function signOut() {
    const database = getClient();
    const { error } = await database.auth.signOut();
    if (error) throw error;
  }

  async function getReservations(userId) {
    const database = getClient();
    const [reservedSpots, myReservations] = await Promise.all([
      getData(database.from("reserved_spots").select("spot_id")),
      getData(database.from("reservations").select("spot_id").eq("user_id", userId))
    ]);
    return {
      reservedSpotIds: reservedSpots.map(({ spot_id }) => spot_id),
      reservationId: myReservations.length ? myReservations[0].spot_id : null
    };
  }

  async function createReservation(spotId, userId) {
    const database = getClient();
    await getData(database.from("reservations").insert({ spot_id: spotId, user_id: userId }));
  }

  async function cancelReservation(spotId, userId) {
    const database = getClient();
    const deleted = await getData(
      database.from("reservations")
        .delete()
        .eq("spot_id", spotId)
        .eq("user_id", userId)
        .select("spot_id")
    );
    if (!deleted.length) {
      throw new Error("No se encontró un apartado tuyo para ese cajón.");
    }
  }

  async function getVehicle(userId) {
    const database = getClient();
    return getData(
      database.from("vehicles").select("model, plate").eq("user_id", userId).maybeSingle()
    );
  }

  async function saveVehicle(userId, model, plate) {
    const database = getClient();
    await getData(
      database.from("vehicles")
        .upsert({ user_id: userId, model, plate }, { onConflict: "user_id" })
    );
  }

  function subscribeToReservedSpots(onChange, onStatus) {
    const database = getClient();
    if (reservedSpotsChannel) {
      database.removeChannel(reservedSpotsChannel);
    }

    reservedSpotsChannel = database
      .channel("sieu-reserved-spots")
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "reserved_spots" },
        onChange
      )
      .subscribe(onStatus);
  }

  function unsubscribeFromReservedSpots() {
    if (!client || !reservedSpotsChannel) return;
    client.removeChannel(reservedSpotsChannel);
    reservedSpotsChannel = null;
  }

  window.SIEU_DATABASE = {
    signIn,
    getSessionUser,
    signOut,
    getReservations,
    createReservation,
    cancelReservation,
    getVehicle,
    saveVehicle,
    subscribeToReservedSpots,
    unsubscribeFromReservedSpots
  };
})();
