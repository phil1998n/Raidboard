// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Zusatzregeln nach Abschnitt 7 der GPL: siehe ADDITIONAL-TERMS.md

package io.github.phil1998n.raidboard.data.api

import com.apollographql.apollo.api.Adapter
import com.apollographql.apollo.api.CustomScalarAdapters
import com.apollographql.apollo.api.json.JsonReader
import com.apollographql.apollo.api.json.JsonWriter

/** Liest BigInt als Zahl oder Text, auch in Schreibweisen wie `1.2e13`. */
object BigIntAdapter : Adapter<Long> {
    override fun fromJson(reader: JsonReader, customScalarAdapters: CustomScalarAdapters): Long {
        val text = reader.nextString() ?: error("BigInt is null")
        return text.toLongOrNull() ?: text.toBigDecimal().toLong()
    }

    override fun toJson(writer: JsonWriter, customScalarAdapters: CustomScalarAdapters, value: Long) {
        writer.value(value)
    }
}
