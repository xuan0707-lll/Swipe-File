package com.inspirationinbox.inspiration_next

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Same rules as apple_discovery/Sources/InboxDiscovery/Discovery.swift. */
class DiscoveryTest {
    private val pin = "22f687d4015a" + "b".repeat(52)

    @Test fun looksForTheServiceNamedAfterThePairedCertificate() {
        val target = InboxDiscovery.Target.of(pin)!!
        assertEquals("_inspire-inbox._tcp", InboxDiscovery.serviceType)
        assertEquals("Inbox-" + pin.take(20), target.serviceName)
        assertEquals(true, target.matches("Inbox-" + pin.take(20), "_inspire-inbox._tcp."))
        assertEquals(true, target.matches("Inbox-" + pin.take(20), "._inspire-inbox._tcp"))
        assertEquals(false, target.matches("Inbox-" + "0".repeat(20), "_inspire-inbox._tcp."))
        assertEquals(false, target.matches("Inbox-" + pin.take(20), "_http._tcp."))
    }

    @Test fun rejectsMalformedFingerprints() {
        for (bad in listOf("", "abc", pin.uppercase(), pin + "0", pin.dropLast(1) + "g")) {
            assertNull(bad, InboxDiscovery.Target.of(bad))
        }
    }

    @Test fun keepsOnlyPrivateAddressesAndPrefersIpv4() {
        val target = InboxDiscovery.Target.of(pin)!!
        assertEquals(InboxDiscovery.Endpoint("192.168.1.20", 19867),
            target.pick(listOf("fd00::5", "8.8.8.8", "192.168.1.20", "10.0.0.2"), 19867))
        assertEquals(InboxDiscovery.Endpoint("fd12:3456::1", 19867),
            target.pick(listOf("2001:db8::1", "fd12:3456::1"), 19867))
        assertNull(target.pick(listOf("8.8.8.8", "127.0.0.1", "169.254.1.1", "2001:db8::1"), 19867))
        assertNull(target.pick(listOf("192.168.1.20"), 0))
        assertNull(target.pick(listOf("192.168.1.20"), 70000))
    }
}
