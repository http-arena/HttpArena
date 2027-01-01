import ba.sake.tupson.Json

object JsonReorder {

  /** Reverses every array in the document, at every depth, and then rotates it right by k places. */
  def apply(json: Json, k: Long): Json = json match {
    case Json.Arr(values) =>
      val size = values.size
      if size == 0 then json
      else {
        // Reversed, then rotated right by shift: the element at i comes from shift - 1 - i, wrapping around.
        val last = Math.floorMod(k, size.toLong).toInt - 1 + size
        Json.Arr(Vector.tabulate(size)(i => apply(values((last - i) % size), k)))
      }
    case Json.Obj(fields) => Json.Obj(fields.map((key, value) => key -> apply(value, k)))
    case other            => other
  }
}
