// Copyright 2026 Mr-Shi123
// SPDX-License-Identifier: Apache-2.0

///|
/// Where the packets of one APID go.
struct Route {
  secondary_header_len : Int32
  handle : (PacketRef, BytesView) -> Unit
}

///|
/// Passes each packet to a handler chosen by its APID.
///
/// The handler of an APID receives the packet and its user data, which is the
/// data field without the first `secondary_header_len` octets registered for
/// the APID. The layout of a secondary header is mission specific, so its
/// length is never taken from the packet. Packets whose APID has no handler
/// go to the default handler; when there is none they are dropped. Idle
/// packets are routed like any other, so filter them first if they are not
/// wanted.
pub struct PacketRouter {
  priv routes : Map[Int32, Route]
  priv mut default : ((PacketRef, BytesView) -> Unit)?
}

///|
/// Creates a router without handlers.
pub fn PacketRouter::new() -> PacketRouter {
  { routes: Map::Map([]), default: None, }
}

///|
/// Registers `handler` for `apid`, replacing what was registered before. The
/// handler gets the user data of each packet, that is the data field without
/// its first `secondary_header_len` octets, 0 by default.
pub fn PacketRouter::on_apid(
  self : PacketRouter,
  apid~ : Int32,
  handler~ : (PacketRef, BytesView) -> Unit,
  secondary_header_len~ : Int32 = 0,
) -> Unit raise PacketError {
  check_field("apid", apid, 0, APID_IDLE)
  check_field(
    "secondary_header_len",
    secondary_header_len,
    0,
    MAX_PACKET_DATA_LENGTH,
  )
  self.routes.set(apid, { secondary_header_len, handle: handler, })
}

///|
/// Registers the handler of packets whose APID has none. It gets the whole
/// data field as user data.
pub fn PacketRouter::on_unregistered(
  self : PacketRouter,
  handler~ : (PacketRef, BytesView) -> Unit,
) -> Unit {
  self.default = Some(handler)
}

///|
/// Passes `packet` to its handler. Returns `False` when the packet was dropped
/// because no handler wants its APID.
pub fn PacketRouter::route(
  self : PacketRouter,
  packet~ : PacketRef,
) -> Bool raise PacketError {
  let (handler, secondary_header_len) = match
    self.routes.get(packet.header.apid) {
    Some(route) => (route.handle, route.secondary_header_len)
    None =>
      match self.default {
        Some(handler) => (handler, 0)
        None => return false
      }
  }
  let user_data = match packet.user_data(secondary_header_len~) {
    Some(user_data) => user_data
    None =>
      raise SecondaryHeaderTooLong(
        secondary_header_len~,
        data_length=packet.data_field().length(),
      )
  }
  handler(packet, user_data)
  true
}
