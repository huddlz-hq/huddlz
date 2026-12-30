@organizer_updates_browser
Feature: Coming back to a huddl whose update was still being read
  Scenario: The update went out while I was away
    Given I sent an update from a huddl's page in my browser, and it's being read
    And my browser loses its connection
    And the update goes out
    When my browser reconnects
    Then I'm told the update was sent
    And there's nothing left to send

  Scenario: The update went out while I was away, and so did another
    Given I sent an update from a huddl's page in my browser, and it's being read
    And my browser loses its connection
    And the update goes out
    And I send another one from my phone
    When my browser reconnects
    Then I'm told the update was sent
    And there's nothing left to send

  Scenario: The update went out while I was away, and was removed again
    Given I sent an update from a huddl's page in my browser, and it's being read
    And my browser loses its connection
    And the update goes out
    And another organizer removes it
    When my browser reconnects
    Then I'm told the update was sent
    And there's nothing left to send

  Scenario: The update goes out once I'm back
    Given I sent an update from a huddl's page in my browser, and it's being read
    And my browser loses its connection
    When my browser reconnects
    And I send it a second time
    Then I'm told it's already being checked
    When the update goes out
    Then I'm told the update was sent
    And there's nothing left to send

  Scenario: What I was still writing is there when I come back
    Given I'm writing an update on a huddl's page in my browser
    And my browser loses its connection
    When my browser reconnects
    Then what I was writing is still there
