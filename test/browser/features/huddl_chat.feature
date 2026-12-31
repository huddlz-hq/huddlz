@huddl_chat_browser
Feature: The chat on a huddl's page, in a browser
  Scenario: The news leads to the chat, and a sent message leaves the box
    Given someone wrote in my huddl's chat while I was away
    When I open the news about it in my browser
    Then the chat is in view
    When I send an answer
    Then the answer is in the chat
    And the box for my message is empty
