@copy_cover_browser
Feature: Keeping my cover choice when a huddl form reconnects
  Background:
    Given I opened a copy of a huddl with a cover

  Scenario: A removed cover stays off my draft
    When I remove the copied cover
    And my browser loses its connection
    And my browser reconnects
    Then the form has no cover
    When I save my huddl draft
    Then my saved draft has no cover

  Scenario: A removed cover stays off after cancelling a new address
    When I remove the copied cover
    And I retitle the copy "Pairing, round two"
    And I start adding a new address and cancel
    And my browser loses its connection
    And my browser reconnects
    Then the form is still a copy titled "Pairing, round two"
    And the form has no cover
    When I save my huddl draft
    Then my saved draft has no cover

  @cover_replacement_recovery
  Scenario: A replacement cover needs to be chosen again after reconnecting
    When I upload a new huddl cover
    And my browser loses its connection
    And my browser reconnects
    Then I am asked to choose my cover file again
    And the form has no cover
    When I save my huddl draft
    Then my saved draft has no cover

  Scenario: Keeping the cover and changing the recurrence survives a reconnect
    When I make the copy repeat monthly until next year
    And my browser loses its connection
    And my browser reconnects
    Then the form still repeats monthly until my chosen date
    And the form still shows the copied cover
